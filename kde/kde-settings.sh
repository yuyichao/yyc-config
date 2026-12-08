#!/bin/sh

# Write (or check) the KDE Plasma 6 settings with kwriteconfig6 / kreadconfig6.
# yyc-mba is the reference machine.
#
# Usage: kde-settings.sh [options] check|apply [settings|shortcuts|all]
#
#   check: read-only. Print every key that differs from what is listed here.
#          Exits with 1 if anything differs.
#   apply: write the keys.
#
# Options:
#   --profile=desktop  lock the screen after 40 minutes (`default` is the same).
#   --profile=vm       no screen locking; the host's lock screen covers the VM.
#   --lock-timeout=MIN override the profile's lock timeout; 0 turns auto lock off.
#
# `apply` saves the options in build/kde-settings (next to install.sh's state),
# and later runs without options use the saved ones. Without saved options, the
# profile follows install.sh's (build/profile: `vm` -> vm), else desktop.
#
# `settings` can be applied at any time; running programs are notified
# (`--notify`) and KWin is told to reconfigure.
# `shortcuts` (kglobalshortcutsrc and the command .desktop files) must be applied
# while not logged into Plasma, e.g. from a TTY or over ssh. On Wayland the
# shortcut daemon (kglobalaccel) runs inside KWin, keeps the shortcuts in memory
# and writes the file back, which would undo the changes.

usage() {
    echo "Usage: $0 [--profile=desktop|vm] [--lock-timeout=MIN] check|apply [settings|shortcuts|all]" >&2
    exit 2
}

profile=
lock_timeout=
while [ $# -gt 0 ]; do
    case "$1" in
        --profile=*) profile=${1#*=} ;;
        --lock-timeout=*) lock_timeout=${1#*=} ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
    esac
    shift
done

# Saved options. Only when run as a file from the repo (not e.g. `sh -s`).
state_file=
saved_profile=
saved_lock_timeout=
saved_from=
if [ -f "$0" ]; then
    build_dir="$(cd "$(dirname "$0")/.." && pwd)/build"
    state_file="$build_dir/kde-settings"
    if [ -f "$state_file" ]; then
        saved_profile=$(sed -n 's/^profile=//p' "$state_file")
        saved_lock_timeout=$(sed -n 's/^lock_timeout=//p' "$state_file")
        saved_from="saved in build/kde-settings"
    elif [ "$(cat "$build_dir/profile" 2>/dev/null)" = vm ]; then
        saved_profile=vm
        saved_from="install.sh's profile"
    fi
fi

# Options given on the command line win; the rest come from the saved ones.
source="command line"
if [ -z "$profile" ]; then
    profile=$saved_profile
    source=${saved_from:-default}
    [ -n "$lock_timeout" ] || lock_timeout=$saved_lock_timeout
fi
custom_lock_timeout=$lock_timeout
case "${profile:-desktop}" in
    desktop|default) profile=desktop; : "${lock_timeout:=40}" ;;
    vm) : "${lock_timeout:=0}" ;;
    *) usage ;;
esac
case "$lock_timeout" in
    ''|*[!0-9]*) usage ;;
esac

mode=$1
what=${2:-all}
case "$mode" in
    check|apply) ;;
    *) usage ;;
esac
case "$what" in
    settings|shortcuts|all) ;;
    *) usage ;;
esac

if [ "$lock_timeout" = 0 ]; then
    echo "Profile: $profile, no auto lock ($source)." >&2
else
    echo "Profile: $profile, lock after $lock_timeout min ($source)." >&2
fi
if [ "$source" = "command line" ] && [ -n "$saved_profile" ] && [ "$saved_profile" != "$profile" ]; then
    echo "Note: this is not the profile $saved_from ($saved_profile)." >&2
fi

T=$(printf '\t')
unset_value='<unset>'
ndiff=0

# Build the `--group a --group b` arguments for the groups in "$@".
# Usage: _kconfig check-function file key value group...
_kconfig() {
    cmp=$1
    file=$2
    key=$3
    value=$4
    shift 4
    gdesc=
    for g; do
        set -- "$@" --group "$g"
        gdesc="$gdesc[$g]"
        shift
    done
    if [ "$mode" = apply ]; then
        kwriteconfig6 --notify --file "$file" "$@" --key "$key" -- "$value"
        return
    fi
    have=$(kreadconfig6 --file "$file" "$@" --key "$key" --default "$unset_value")
    if ! "$cmp" "$have" "$value"; then
        ndiff=$((ndiff + 1))
        printf '%s %s %s\n    have: %s\n    want: %s\n' "${file##*/}" "$gdesc" "$key" \
               "$have" "$value" | sed "s/$T/\\\\t/g"
    fi
}

_cmp_exact() {
    [ "$1" = "$2" ]
}

# Shortcut entries are `active,default,Friendly Name`. The default and the
# (translated) name are filled in by the program that owns the shortcut,
# so only the active keys are compared.
_shortcut_active() {
    case "$1" in
        ,*) ;;
        *) printf '%s\n' "$1" | sed 's/\([^\\]\),.*/\1/' ;;
    esac
}

_cmp_shortcut() {
    [ "$(_shortcut_active "$1")" = "$(_shortcut_active "$2")" ]
}

# kset file key value group...
kset() {
    _kconfig _cmp_exact "$@"
}

# kdel file key group...
kdel() {
    file=$1
    key=$2
    shift 2
    gdesc=
    for g; do
        set -- "$@" --group "$g"
        gdesc="$gdesc[$g]"
        shift
    done
    if [ "$mode" = apply ]; then
        kwriteconfig6 --notify --file "$file" "$@" --key "$key" --delete
        return
    fi
    have=$(kreadconfig6 --file "$file" "$@" --key "$key" --default "$unset_value")
    if [ "$have" != "$unset_value" ]; then
        ndiff=$((ndiff + 1))
        printf '%s %s %s\n    have: %s\n    want: <unset>\n' "${file##*/}" "$gdesc" \
               "$key" "$have" | sed "s/$T/\\\\t/g"
    fi
}

# kshortcut component action active default name
# Multiple keys are separated by "$T". A literal comma in a key is written `\,`.
kshortcut() {
    _kconfig _cmp_shortcut kglobalshortcutsrc "$2" "$3,$4,$5" "$1"
}

# kcommand action keys desktop-file
# Shortcut for a .desktop file (`[services]` group). Value is just the keys.
kcommand() {
    _kconfig _cmp_exact kglobalshortcutsrc "$2" "$3" services "$1"
}

# kdesktop name command
# A hidden .desktop file that runs `command`, for use with `kcommand`.
kdesktop() {
    f="${XDG_DATA_HOME:-$HOME/.local/share}/applications/$1"
    if [ "$mode" = apply ]; then
        mkdir -p "${f%/*}"
    fi
    kset "$f" Type Application 'Desktop Entry'
    kset "$f" Name "$2" 'Desktop Entry'
    kset "$f" Exec "$2" 'Desktop Entry'
    kset "$f" NoDisplay true 'Desktop Entry'
    kset "$f" StartupNotify false 'Desktop Entry'
    kset "$f" X-KDE-GlobalAccel-CommandShortcut true 'Desktop Entry'
}

# kservice name.desktop name exec icon
# A minimal copy of a non-KDE application's .desktop file in
# ~/.local/share/kglobalaccel/, which only kglobalaccel reads (the menu and
# launcher don't). Upgrading the package briefly removes its file in
# /usr/share/applications, and kglobalaccel would then drop the app's
# shortcut from the running session.
kservice() {
    f="${XDG_DATA_HOME:-$HOME/.local/share}/kglobalaccel/$1"
    if [ "$mode" = apply ]; then
        mkdir -p "${f%/*}"
    fi
    kset "$f" Type Application 'Desktop Entry'
    kset "$f" Name "$2" 'Desktop Entry'
    kset "$f" Exec "$3" 'Desktop Entry'
    kset "$f" Icon "$4" 'Desktop Entry'
}

# kremove path
kremove() {
    [ -e "$1" ] || return 0
    if [ "$mode" = apply ]; then
        rm -f -- "$1"
        return
    fi
    ndiff=$((ndiff + 1))
    printf '%s\n    want: removed\n' "$1"
}

# klistadd file key item group
# Add `item` to the comma-separated list `key`, keeping the entries already there.
klistadd() {
    have=$(kreadconfig6 --file "$1" --group "$4" --key "$2")
    case ",$have," in
        *",$3,"*) return ;;
    esac
    kset "$1" "$2" "${have:+$have,}$3" "$4"
}

settings() {
    ## Workspace: 8 desktops in 2 rows, wrapping around
    kset kwinrc Number 8 Desktops
    kset kwinrc Rows 2 Desktops
    kset kwinrc RollOverDesktops true Windows
    # No screen edge actions (the only default one is top-left -> Overview)
    kset kwinrc BorderActivate 9 Effect-overview
    # Meta alone doesn't open the launcher
    kset kwinrc Meta '' ModifierOnlyShortcuts

    ## Effects
    kset kwinrc kwin4_effect_fadedesktopEnabled true Plugins
    kset kwinrc slideEnabled false Plugins
    kset kwinrc touchpointsEnabled true Plugins
    kset kwinrc kwin4_effect_translucencyEnabled true Plugins
    # Meta+H/J/K/L window switching (needs kwin-script-switching-git)
    kset kwinrc kwin-script-switchingEnabled true Plugins

    ## Window management
    kset kwinrc CommandAll1 'Activate, raise and move' MouseBindings
    kset kwinrc ButtonsOnLeft MNS org.kde.kdecoration2
    kset kwinrc ButtonsOnRight IAX org.kde.kdecoration2
    kset kwinrc BorderSize Tiny org.kde.kdecoration2
    kset kwinrc BorderSizeAuto false org.kde.kdecoration2
    kset kwinrc ShowToolTips false org.kde.kdecoration2

    ## Input method: fcitx5 as the KWin virtual keyboard
    kset kwinrc InputMethod /usr/share/applications/fcitx5-wayland-launcher.desktop Wayland

    ## Keyboard (remapping is done by keyd, not XKB options)
    kset kcminputrc RepeatDelay 300 Keyboard
    kset kcminputrc RepeatRate 100 Keyboard
    # 1: turn NumLock off at login
    kset kcminputrc NumLock 1 Keyboard
    kset kxkbrc Use true Layout
    kset kxkbrc LayoutList us Layout
    kset kxkbrc Options '' Layout
    kset kxkbrc ResetOldOptions true Layout

    ## Screen locking
    if [ "$lock_timeout" = 0 ]; then
        kset kscreenlockerrc Autolock false Daemon
    else
        # Auto lock is on by default
        kdel kscreenlockerrc Autolock Daemon
        kset kscreenlockerrc Timeout "$lock_timeout" Daemon
    fi

    ## Session and misc
    kset ksmserverrc loginMode emptySession General
    kset baloofilerc Indexing-Enabled false 'Basic Settings'
    kset krunnerrc baloosearchEnabled false Plugins
    kset kdeglobals SingleClick false KDE
    kset kdeglobals Size 32 PanelIcons
    kset kaccessrc SystemBell false Bell
    # Profile installed by konsole/install.sh
    kset konsolerc DefaultProfile Shell.profile 'Desktop Entry'
    # Share ~/Share into KRDC's RDP sessions
    kset krdcrc ShareMedia "$HOME/Share" RDP

    ## Window rules
    # BambuStudio: no KWin decoration on its normal windows. Same id as the rule
    # first made in System Settings on the vm, so it isn't added twice there.
    rule=a8e74372-82ed-4024-ad85-884d66ceb839
    kset kwinrulesrc Description 'Application settings for BambuStudio' "$rule"
    kset kwinrulesrc clientmachine localhost "$rule"
    kset kwinrulesrc wmclass 'bambu-studio BambuStudio' "$rule"
    kset kwinrulesrc wmclasscomplete true "$rule"
    # 1: exact match
    kset kwinrulesrc wmclassmatch 1 "$rule"
    # 1: normal windows
    kset kwinrulesrc types 1 "$rule"
    kset kwinrulesrc decorationpolicy none "$rule"
    # 3: apply initially
    kset kwinrulesrc decorationpolicyrule 3 "$rule"
    klistadd kwinrulesrc Order "$rule" General

    ## VM: keep Parallels Tools' clipboard helper (prlcp, a 1x1 window titled
    ## "Parallels Shared Clipboard") out of the task bar, pager and task switcher
    if [ "$profile" = vm ]; then
        rule=parallels-clipboard
        kset kwinrulesrc Description 'Hide Parallels Shared Clipboard' "$rule"
        kset kwinrulesrc wmclass prlcp "$rule"
        # 1: exact match
        kset kwinrulesrc wmclassmatch 1 "$rule"
        for p in skiptaskbar skippager skipswitcher; do
            kset kwinrulesrc "$p" true "$rule"
            # 2: force
            kset kwinrulesrc "${p}rule" 2 "$rule"
        done
        klistadd kwinrulesrc Order "$rule" General
    fi
}

shortcuts() {
    ## Lock and global
    kshortcut ksmserver 'Lock Session' "Screensaver${T}Ctrl+Alt+L" "Screensaver${T}Meta+L" 'Lock Session'
    kshortcut 'KDE Keyboard Layout Switcher' 'Switch to Next Keyboard Layout' none Meta+Alt+K 'Switch to Next Keyboard Layout'
    kshortcut plasmashell 'activate application launcher' Alt+F1 "Meta${T}Alt+F1" 'Activate Application Launcher'
    kshortcut plasmashell clipboard_action Ctrl+Alt+X none 'Toggle Automatic Popping Up of Action Menu'
    kshortcut plasmashell repeat_action Ctrl+Alt+R none 'Manually Invoke Action on Current Clipboard'
    kshortcut plasmashell 'next activity' Meta+A none 'Walk through activities'
    kshortcut plasmashell 'previous activity' Meta+Shift+A none 'Walk through activities (Reverse)'

    ## Windows
    kshortcut kwin 'Window Close' Meta+Shift+C Alt+F4 'Close Window'
    kshortcut kwin 'Window Maximize' Meta+Shift+M Meta+PgUp 'Maximize Window'
    kshortcut kwin 'Window Minimize' 'Meta+\,' Meta+PgDown 'Minimize Window'
    kshortcut kwin 'Kill Window' Ctrl+Alt+Esc Meta+Ctrl+Esc 'Kill Window'
    kshortcut kwin 'Activate Window Demanding Attention' Ctrl+Alt+A Meta+Ctrl+A 'Activate Window Demanding Attention'
    kshortcut kwin 'Show Desktop' none Meta+D 'Peek at Desktop'

    ## Quick tiling
    kshortcut kwin 'Window Quick Tile Left' "Meta+Left${T}Meta+Shift+H${T}Meta+Ctrl+B" Meta+Left 'Quick Tile Window to the Left'
    kshortcut kwin 'Window Quick Tile Right' "Meta+Right${T}Meta+Shift+L${T}Meta+Ctrl+F" Meta+Right 'Quick Tile Window to the Right'
    kshortcut kwin 'Window Quick Tile Top' "Meta+Up${T}Meta+Shift+K" Meta+Up 'Quick Tile Window to the Top'
    kshortcut kwin 'Window Quick Tile Bottom' "Meta+Down${T}Meta+Shift+J" Meta+Down 'Quick Tile Window to the Bottom'
    kshortcut kwin 'Window Quick Tile Top Left' 'Meta+{' none 'Quick Tile Window to the Top Left'
    kshortcut kwin 'Window Quick Tile Top Right' 'Meta+}' none 'Quick Tile Window to the Top Right'
    kshortcut kwin 'Window Quick Tile Bottom Left' 'Meta+[' none 'Quick Tile Window to the Bottom Left'
    kshortcut kwin 'Window Quick Tile Bottom Right' 'Meta+]' none 'Quick Tile Window to the Bottom Right'

    ## Window switching: Meta+H/J/K/L (kwin-script-switching), not Meta+Alt+arrows
    kshortcut kwin 'SWITCHING: Switch left' Meta+H none 'Switch to left window (no wrapping)'
    kshortcut kwin 'SWITCHING: Switch down' Meta+J none 'Switch to window below (no wrapping)'
    kshortcut kwin 'SWITCHING: Switch up' Meta+K none 'Switch to window above (no wrapping)'
    kshortcut kwin 'SWITCHING: Switch right' Meta+L none 'Switch to right window (no wrapping)'
    kshortcut kwin 'Switch Window Left' none Meta+Alt+Left 'Switch to Window to the Left'
    kshortcut kwin 'Switch Window Down' none Meta+Alt+Down 'Switch to Window Below'
    kshortcut kwin 'Switch Window Up' none Meta+Alt+Up 'Switch to Window Above'
    kshortcut kwin 'Switch Window Right' none Meta+Alt+Right 'Switch to Window to the Right'
    kshortcut kwin 'Walk Through Windows' Alt+Tab "Alt+Tab${T}Meta+Tab" 'Walk Through Windows'
    kshortcut kwin 'Walk Through Windows (Reverse)' Alt+Shift+Tab "Alt+Shift+Tab${T}Meta+Shift+Tab" 'Walk Through Windows (Reverse)'
    kshortcut kwin 'Walk Through Windows of Current Application' 'Alt+`' "Alt+\`${T}Meta+\`" 'Walk Through Windows of Current Application'
    kshortcut kwin 'Walk Through Windows of Current Application (Reverse)' 'Alt+~' "Alt+~${T}Meta+~" 'Walk Through Windows of Current Application (Reverse)'

    ## Desktops
    kshortcut kwin 'Switch One Desktop to the Left' Meta+Ctrl+H Meta+Ctrl+Left 'Switch One Desktop to the Left'
    kshortcut kwin 'Switch One Desktop Down' Meta+Ctrl+J Meta+Ctrl+Down 'Switch One Desktop Down'
    kshortcut kwin 'Switch One Desktop Up' Meta+Ctrl+K Meta+Ctrl+Up 'Switch One Desktop Up'
    kshortcut kwin 'Switch One Desktop to the Right' Meta+Ctrl+L Meta+Ctrl+Right 'Switch One Desktop to the Right'
    kshortcut kwin 'Switch to Next Desktop' Meta+N none 'Switch to Next Desktop'
    kshortcut kwin 'Switch to Previous Desktop' Meta+P none 'Switch to Previous Desktop'
    kshortcut kwin 'Window to Next Desktop' Meta+Shift+N none 'Window to Next Desktop'
    kshortcut kwin 'Window to Previous Desktop' Meta+Shift+P none 'Window to Previous Desktop'
    for i in 1 2 3 4; do
        kshortcut kwin "Switch to Desktop $i" "Ctrl+F$i" "Ctrl+F$i${T}Meta+F$i" "Switch to Desktop $i"
    done

    ## Overview / present windows (no Meta+F* duplicates)
    kshortcut kwin Overview Meta+O Meta+W 'Toggle Overview'
    kshortcut kwin 'Grid View' Meta+G Meta+G 'Toggle Grid View'
    kshortcut kwin Expose Ctrl+F9 "Ctrl+F9${T}Meta+F9" 'Toggle Present Windows (Current desktop)'
    kshortcut kwin ExposeAll "Launch (C)${T}Ctrl+F10" "Launch (C)${T}Ctrl+F10${T}Meta+F10" 'Toggle Present Windows (All desktops)'
    kshortcut kwin ExposeClass Ctrl+F7 "Ctrl+F7${T}Meta+F7" 'Toggle Present Windows (Window class)'
    kshortcut kwin view_zoom_in Meta+= "Meta++${T}Meta+=" 'Zoom In'

    ## Defaults that clash with the ones above
    kshortcut wacomtablet 'Map to fullscreen' none Meta+Ctrl+F 'Map to Fullscreen'
    kshortcut wacomtablet 'Toggle stylus mode' none Meta+Ctrl+S 'Toggle the Stylus Tool Relative/Absolute'
    kcommand org.kde.kscreen.desktop ShowOSD Display

    ## Media keys: KDE defaults
    kshortcut mediacontrol playpausemedia 'Media Play' 'Media Play' 'Play/Pause media playback'
    kshortcut mediacontrol pausemedia 'Media Pause' 'Media Pause' 'Pause media playback'
    kshortcut mediacontrol nextmedia 'Media Next' 'Media Next' 'Media playback next'
    kshortcut mediacontrol previousmedia 'Media Previous' 'Media Previous' 'Media playback previous'

    ## Applications
    kservice emacs.desktop Emacs 'emacs %F' emacs
    kcommand emacs.desktop _launch Meta+E
    kservice firefox.desktop Firefox '/usr/lib/firefox/firefox %u' firefox
    kcommand firefox.desktop _launch Meta+C
    kcommand org.kde.dolphin.desktop _launch Meta+D
    kcommand org.kde.konsole.desktop NewWindow Meta+Return
    kcommand org.kde.krunner.desktop _launch "Search${T}Alt+F2${T}Meta+R"
    kcommand org.kde.plasma.emojier.desktop _launch none
    kcommand org.kde.screenreader.desktop toggleScreenReader none

    ## Screenshots: Print / Meta+S open Spectacle, Meta+Shift+S region,
    ## Meta+Ctrl+S window under cursor; Spectacle's own shortcuts off.
    kcommand org.kde.spectacle.desktop _launch "Print${T}Meta+S"
    kcommand org.kde.spectacle.desktop RecordRegion Meta+Shift+R
    kcommand org.kde.spectacle.desktop ActiveWindowScreenShot none
    kcommand org.kde.spectacle.desktop FullScreenScreenShot none
    kcommand org.kde.spectacle.desktop RectangularRegionScreenShot none
    kcommand org.kde.spectacle.desktop WindowUnderCursorScreenShot none
    kdesktop spectacle.desktop 'spectacle -r'
    kcommand spectacle.desktop _launch Meta+Shift+S
    kdesktop spectacle-2.desktop 'spectacle -u'
    kcommand spectacle-2.desktop _launch Meta+Ctrl+S

    ## No longer used: Clementine and the KAlarm custom command
    for k in _k_friendly_name next_album next_track play_pause prev_track stop; do
        kdel kglobalshortcutsrc "$k" Clementine
    done
    kdel kglobalshortcutsrc _launch services '{188ea128-42e4-40be-af3a-a0625fd76261}.desktop'
    kremove "${XDG_DATA_HOME:-$HOME/.local/share}/kglobalaccel/{188ea128-42e4-40be-af3a-a0625fd76261}.desktop"
}

if [ "$mode" = apply ] && [ "$what" != settings ] && pgrep -u "$(id -u)" -x kwin_wayland > /dev/null; then
    echo "Plasma is running for this user; log out and apply shortcuts from a TTY or ssh." >&2
    echo "(KWin's kglobalaccel would overwrite kglobalshortcutsrc.)" >&2
    exit 1
fi

case "$what" in
    settings) settings ;;
    shortcuts) shortcuts ;;
    all)
        settings
        shortcuts
        ;;
esac

if [ "$mode" = check ]; then
    [ "$ndiff" = 0 ] && exit 0
    echo "$ndiff difference(s)" >&2
    exit 1
fi

if [ -n "$state_file" ]; then
    mkdir -p "${state_file%/*}" &&
        printf 'profile=%s\nlock_timeout=%s\n' "$profile" "$custom_lock_timeout" > "$state_file"
fi

if pgrep -u "$(id -u)" -x kwin_wayland > /dev/null; then
    dbus-send --session --type=method_call --dest=org.kde.KWin /KWin org.kde.KWin.reconfigure
    echo "Applied. Some settings (keyboard, input method) take effect at next login." >&2
fi
