#!/usr/bin/python3

# Check or apply the fcitx5 settings through fcitx5's D-Bus controller, the
# same way the KDE settings page (kcm-fcitx5) does: read the running fcitx5's
# settings with GetConfig, overlay the values below and send them back with
# SetConfig. fcitx5 then saves its own files. Copying the files instead doesn't
# work while fcitx5 runs (it saves its in-memory settings over them), and the
# files have localized comments, so they differ between machines anyway.
#
# Usage: fcitx5-settings.py check|apply
#
#   check: read-only. Print every value that differs. Exits with 1 if any.
#   apply: set the values. fcitx5 has to be running in the session.
#
# Only values that differ from fcitx5's defaults are listed (yyc-mba's).
# A list of keys is a Python list; [] clears the default keys.

import json
import subprocess
import sys

SETTINGS = {
    'global': {
        'Hotkey': {
            'TriggerKeys': ['Alt+space'],
            'EnumerateGroupForwardKeys': [],
            'EnumerateGroupBackwardKeys': [],
            'TogglePreedit': [],
        },
        'Behavior': {
            'DefaultPageSize': '6',
        },
    },
    'addon/pinyin': {
        'PageSize': '6',
        'PredictionSize': '10',
        'CloudPinyinEnabled': 'True',
        'ForgetWord': [],
        'PrevPage': ['minus', 'Up', 'KP_Up'],
        'NextPage': ['equal', 'Down', 'KP_Down'],
        'ChooseCharFromPhrase': ['bracketleft', 'bracketright'],
    },
    # Chinese punctuation off
    'addon/punctuation': {
        'Enabled': 'False',
    },
    'addon/quickphrase': {
        'TriggerKey': ['Control+period'],
    },
}

# The input method group (`profile`); its name is localized, so the current
# group is used.
GROUP_LAYOUT = 'us'
GROUP_IMS = ['keyboard-us', 'pinyin']
GROUP_DEFAULT_IM = 'pinyin'


def controller(method, *args):
    cmd = ['busctl', '--user', '--json=short', 'call', 'org.fcitx.Fcitx5',
           '/controller', 'org.fcitx.Fcitx.Controller1', method, *args]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.exit(f'{method} failed (is fcitx5 running?): {res.stderr.strip()}')
    return json.loads(res.stdout)['data'] if res.stdout.strip() else None


def from_dbus(v):
    if v['type'] == 'a{sv}':
        return {k: from_dbus(x) for k, x in v['data'].items()}
    return v['data']


# A list of keys is stored as {'0': key0, '1': key1, ...}; an empty one as ''.
def normalize(v):
    if isinstance(v, list):
        v = {str(i): k for i, k in enumerate(v)}
    if v == '' or v == {}:
        return {}
    return v


def to_busctl(d):
    args = [str(len(d))]
    for k, v in d.items():
        if isinstance(v, dict):
            args += [k, 'a{sv}', *to_busctl(v)]
        else:
            args += [k, 's', v]
    return args


def show(v):
    v = normalize(v)
    if isinstance(v, dict):
        return '[' + ', '.join(v.values()) + ']'
    return repr(v)


def diff_config(name, want, have, path=()):
    diffs = []
    for k, w in want.items():
        h = have.get(k) if isinstance(have, dict) else None
        if isinstance(w, dict):
            diffs += diff_config(name, w, h or {}, path + (k,))
        elif normalize(w) != normalize(h if h is not None else ''):
            diffs.append((name, '/'.join(path + (k,)), h, w))
    return diffs


def merge(have, want):
    out = dict(have)
    for k, w in want.items():
        if isinstance(w, dict):
            out[k] = merge(have.get(k) or {}, w)
        else:
            w = normalize(w)
            out[k] = w if w != {} else ''
    return out


def group_info():
    group = controller('CurrentInputMethodGroup')[0]
    info = controller('FullInputMethodGroupInfo', 's', group)
    # (name, default input method, default layout, ..., input methods)
    return group, info[1], info[2], [item[0] for item in info[4]]


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ('check', 'apply'):
        sys.exit(f'Usage: {sys.argv[0]} check|apply')
    apply = sys.argv[1] == 'apply'
    diffs = []
    for name, want in SETTINGS.items():
        uri = f'fcitx://config/{name}'
        have = from_dbus(controller('GetConfig', 's', uri)[0])
        d = diff_config(name, want, have)
        # Always set when applying, so fcitx5 (re)writes its file even if the
        # running values already match (e.g. after install.sh removed the old copies).
        if apply:
            controller('SetConfig', 'sv', uri, 'a{sv}', *to_busctl(merge(have, want)))
        diffs += d
    group, default_im, layout, ims = group_info()
    if layout != GROUP_LAYOUT or ims != GROUP_IMS or default_im != GROUP_DEFAULT_IM:
        diffs.append(('profile', group, f'{layout}: {", ".join(ims)} (default {default_im})',
                      f'{GROUP_LAYOUT}: {", ".join(GROUP_IMS)} (default {GROUP_DEFAULT_IM})'))
    if apply:
        items = [x for im in GROUP_IMS for x in (im, '')]
        controller('SetInputMethodGroupInfo', 'ssa(ss)', group, GROUP_LAYOUT,
                   str(len(GROUP_IMS)), *items)
    for name, key, have, want in diffs:
        print(f'{name} {key}\n    have: {show(have) if name != "profile" else have}'
              f'\n    want: {show(want) if name != "profile" else want}')
    if not apply and diffs:
        print(f'{len(diffs)} difference(s)', file=sys.stderr)
        sys.exit(1)


main()
