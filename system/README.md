# System configuration

Not automated. `etc/` mirrors `/etc`; install a file with
`install -Dm644 etc/<path> /etc/<path>` (as root, from this directory) and run the
step listed with it. `vm/etc/` holds the variants for a VM. Compare an installed
file with `diff etc/<path> /etc/<path>`.

Prefer drop-in files (`*.d/`) over editing files owned by a package, so that package
updates don't leave `.pacnew` files to merge.

## Files

### keyd: `etc/keyd/yyc.conf` (all machines)

Ctrl+Q/E/B/F/P/N/D act as Home/End/Left/Right/Up/Down/Delete. Caps Lock is Esc
on tap; held together with Ctrl (the `origin` layer) it sends the original
Ctrl+key.

```sh
install -Dm644 etc/keyd/yyc.conf /etc/keyd/yyc.conf
systemctl enable --now keyd
keyd reload   # after changing the file
journalctl -u keyd -b | grep -A1 CONFIG   # should show no WARNING
```

In a VM whose host doesn't pass Caps Lock through (Parallels: remap Caps Lock to
Esc on the host), use `vm/etc/keyd/yyc.conf` instead. It also treats Esc like
Caps Lock.

### rr/gdb: `etc/sysctl.d/10-rr.conf` (machines where rr can run)

`kernel.perf_event_paranoid = 1`, `kernel.yama.ptrace_scope = 0`. Skip on VMs
without performance counters. Also install it on hardware rr doesn't support yet
if the goal is to work on that support.

```sh
install -Dm644 etc/sysctl.d/10-rr.conf /etc/sysctl.d/10-rr.conf
sysctl --system
```

### zswap: `etc/tmpfiles.d/zswap.conf` (all machines whose kernel doesn't default to it)

```sh
grep -H . /sys/module/zswap/parameters/{enabled,compressor}   # want Y / zstd
install -Dm644 etc/tmpfiles.d/zswap.conf /etc/tmpfiles.d/zswap.conf
systemd-tmpfiles --create /etc/tmpfiles.d/zswap.conf
```

### Samba: `etc/samba/smb.conf` (all machines)

Standalone server; LAN and Tailscale clients allowed; user shares (Dolphin's
"Share" tab) for the user's group.

```sh
pacman -S --needed samba
install -Dm644 etc/samba/smb.conf /etc/samba/smb.conf
install -dm1770 -o root -g yuyichao /var/lib/samba/usershares
testparm -s >/dev/null
systemctl enable --now smb nmb
smbpasswd -a yuyichao   # only for password (non-guest) access
```

### sudo: `etc/sudoers.d/wheel` (all machines)

```sh
visudo -cf etc/sudoers.d/wheel && install -Dm440 etc/sudoers.d/wheel /etc/sudoers.d/wheel
```

### makepkg: `etc/makepkg.conf.d/packager.conf` (optional)

Sets `PACKAGER` for locally built packages.

```sh
install -Dm644 etc/makepkg.conf.d/packager.conf /etc/makepkg.conf.d/packager.conf
```

### NetworkManager with iwd: `etc/NetworkManager/conf.d/wifi_backend.conf` (optional)

Used on yyc-mba. Needs `iwd` installed and `iwd.service` enabled.

```sh
install -Dm644 etc/NetworkManager/conf.d/wifi_backend.conf /etc/NetworkManager/conf.d/wifi_backend.conf
systemctl restart NetworkManager
```

### SDDM X server: `etc/sddm.conf.d/dpi.conf` (per machine)

Edit `-dpi` to 96 × the display scale (2 → 192, 1.5 → 144) before installing.
`-s 0 -dpms` keeps the greeter from blanking and switching off the screen after
10 minutes (X's default). Keep all X server arguments in this one file: another
file setting `ServerArguments` would replace this line, not add to it. Takes
effect the next time SDDM starts its X server (reboot, or after logging out).

```sh
install -Dm644 etc/sddm.conf.d/dpi.conf /etc/sddm.conf.d/dpi.conf
```

### Lid on AC: `etc/systemd/logind.conf.d/lid.conf` (laptops)

PowerDevil handles the lid only inside a Plasma session. With nobody logged in,
logind's default suspends on lid close even on AC; this makes it ignore the lid
on AC. On battery it still suspends, and a docked lid (external display) is
still ignored.

```sh
install -Dm644 etc/systemd/logind.conf.d/lid.conf /etc/systemd/logind.conf.d/lid.conf
systemctl reload systemd-logind
busctl get-property org.freedesktop.login1 /org/freedesktop/login1 \
  org.freedesktop.login1.Manager HandleLidSwitchExternalPower   # want s "ignore"
```

### sshd passwords: `etc/ssh/sshd_config.d/50-password-tailscale.conf` (all machines)

Password logins only over Tailscale (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) and
only for `yuyichao`; root, other accounts and any other address (LAN, or an
`ssh -R` tunnel, which arrives from localhost) need a key. Add a user to the
`User` list to allow them too. `100.64.0.0/10` is also the carrier-grade NAT range
some ISPs use, so on a machine reachable from such a network the rule is looser
than "Tailscale only".

```sh
install -Dm644 etc/ssh/sshd_config.d/50-password-tailscale.conf /etc/ssh/sshd_config.d/50-password-tailscale.conf
sshd -t
for a in yuyichao@100.100.1.1 root@100.100.1.1 yuyichao@127.0.0.1; do
  sshd -T -C user=${a%@*},host=x,addr=${a#*@} | grep -i '^passwordauthentication'
done   # want yes, no, no
systemctl reload sshd
```

## Steps without a file

### pacman

Edit `/etc/pacman.conf` (it is owned by pacman, so merge its `.pacnew`s later):

- Uncomment `Color`; `ParallelDownloads = 5`.
- Add the archlinuxcn repo before `[core]`:

  ```ini
  [archlinuxcn]
  Server = https://repo.archlinuxcn.org/$arch
  ```

Then install the keyrings: `pacman -Sy archlinuxcn-keyring`, plus
`archlinuxarm-keyring` on aarch64 (the `[alarm]` repos).

### Private repo `[yyc]` (all machines, after `[archlinuxcn]`)

Packages that can't be redistributed, built by the yyc-repo builders and served from
`repos.yuyichao.com` with one token per machine. The tokens are kept only in the
Notion setup note, never in this repository. Make one on the repo server with
`yyc-repo-admin add-client <hostname>`.

Packages and the database are both signed. Their keys come in `yyc-keyring`, which is
signed by the owner key `D88390B2991F8242FABD2A3C07F45E2A1937DD32`; pacman trusts that
key through `archlinuxcn-keyring`. `yyc-install-keyring` downloads `yyc-keyring`
with any package extension makepkg can produce, checks that it is signed by that key
and that pacman's keyring trusts it, and installs it. Later keyring updates come with
`pacman -Syu`. The server side (repo server, build servers, `yyc-keyring` itself)
lives in the yyc-repo repository.

Add to the end of `/etc/pacman.conf`, in an editor so the token stays out of the
shell history:

```ini
[yyc]
Server = https://<hostname>:<TOKEN>@repos.yuyichao.com/yyc/os/$arch
```

This uses the global `SigLevel` (`Required DatabaseOptional` by default). A stricter
one also works, globally or as `SigLevel = Required` in `[yyc]`: every package has a
`.sig`, and `yyc.db` and `yyc.files` are signed by the database key in `yyc-keyring`.

`pacman.conf` is world-readable, so every local user can read the token. That's fine
on single-user machines, and the token only gives read access to the repo. On a
machine with other users, put the `Server =` line in a separate file such as
`/etc/pacman.d/yyc-mirror` and use `Include = /etc/pacman.d/yyc-mirror` instead.
Make that file `root:wheel 0640`, not `0600`: pacman reads every `Include` for every
command, so an unreadable file breaks `pacman -Q`, `pacman-conf`, paru and
`checkupdates` for users who can't read it.

Then, from this directory:

```sh
./yyc-install-keyring       # as root; never prints the token
pacman -Syu
```

If `pacman -Sy` ran after adding `[yyc]` but before `yyc-install-keyring`, the
downloaded `yyc.db` can't be verified, and pacman refuses every transaction until
it's gone. The script then removes `yyc.db` and `yyc.db.sig` from the sync directory
and retries the install once. If pacman first offers to import the database key, `n`
skips a keyserver lookup that would fail anyway.

`./yyc-install-keyring --check FILE` verifies a downloaded `yyc-keyring` package and
its `.sig` without installing it.

### Kernel upgrades without a reboot

`kernel-modules-hook` (all machines) saves the running kernel's modules before a
kernel upgrade and puts them back afterwards, so modules (e.g. `cifs`) still load
until the next reboot. At boot, its cleanup service moves the module directories
no package owns to `/usr/lib/modules/.old/`, which a tmpfiles rule empties after
4 weeks.

```sh
pacman -S --needed kernel-modules-hook
systemctl enable linux-modules-cleanup.service
```

### Locale, time, hostname

```sh
sed -i -E 's/^#(en_US.UTF-8|zh_CN.UTF-8) /\1 /' /etc/locale.gen && locale-gen
localectl set-locale LANG=en_US.UTF-8   # or zh_CN.UTF-8
timedatectl set-timezone America/New_York
timedatectl set-ntp true                # real machines; a Parallels VM uses the host clock
hostnamectl set-hostname <tailscale-name>
```

### Account

```sh
useradd -m -U -G wheel,uucp -s /usr/bin/zsh yuyichao
passwd yuyichao
chfn -f 'Yichao Yu' yuyichao
gpasswd -a yuyichao wireshark           # after installing wireshark-qt
# optional: vboxusers (VirtualBox), docker
```

Other device groups (`video`, `audio`, `storage`, `lp`, ...) aren't needed: logind
gives the logged-in user access to those devices.

### Network and DNS

NetworkManager on real machines; systemd-networkd in a VM whose network the host
manages. Either way, systemd-resolved in stub mode. Change `/etc/resolv.conf` only
while tailscaled is stopped, since it remembers and restores the file it found:

```sh
systemctl stop tailscaled
systemctl enable --now systemd-resolved
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
systemctl start tailscaled
resolvectl status          # tailscale0: 100.100.100.100 and the ts.net search domain
rm -f /etc/resolv.pre-tailscale-backup.conf
```

### Services

```sh
systemctl enable --now sshd sddm cups.socket postfix tailscaled keyd et
systemctl enable --now docker.socket            # dockerd starts on first use;
systemctl disable docker.service                # keep the service itself disabled
systemctl enable --now bluetooth                # not in a VM
systemctl enable --now NetworkManager           # or systemd-networkd in a VM
systemctl enable --now systemd-timesyncd        # not in a Parallels VM
systemctl enable --now rustdesk                 # from the rustdesk-drm package (archlinuxcn)
systemctl enable --now tlp tlp-pd               # laptops using TLP (tlp + tlp-pd packages)
systemctl --user enable --now ssh-agent.socket  # as the user; see ../environment/
```

`smb`/`nmb` and `systemd-resolved` are above. Laptops not using TLP have no power
daemon for now (power-profiles-daemon conflicts with tlp-pd).

### RustDesk

Settings → Security: enable direct IP access, set a permanent password, and set
the IP whitelist to the Tailscale range `100.64.0.0/10`. The password is stored
in its config files, so they aren't kept here.

To edit the config file (`[options]` in `~/.config/rustdesk/RustDesk2.toml`, e.g.
`whitelist = '100.64.0.0/10'`) instead, stop RustDesk first
(`systemctl stop rustdesk`, and quit the GUI). Otherwise the running
service (`rustdesk --service`, as root, with its own copy in
`/root/.config/rustdesk/`) writes its settings back over the edit.

## Not kept

fstab, crypttab, boot loader entries, kernel command line, mkinitcpio: UUIDs and
hardware differ per machine. Credentials (e.g. CIFS `credentials=` files) never go
in this repo.
