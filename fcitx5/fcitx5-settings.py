#!/usr/bin/python3

# Check or apply the fcitx5 settings.
#
# Usage: fcitx5-settings.py [--files] check|apply
#
#   check: read-only. Print every value that differs. Exits with 1 if any.
#   apply: set the values.
#
# By default this goes through the running fcitx5's D-Bus controller, the same
# way the KDE settings page (kcm-fcitx5) does: read the settings with
# GetConfig, overlay the values below and send them back with SetConfig, so
# fcitx5 saves its own files. Copying files doesn't work while fcitx5 runs (it
# saves its in-memory settings over them).
#
# --files works on the config files instead, for when fcitx5 isn't running
# (logged out, or before it's installed); `apply --files` refuses while fcitx5
# runs in the session. It writes only the keys below into each file and keeps
# the rest. fcitx5 loads each file with missing keys reset to their defaults
# (Configuration::load with partial=false), so a file with only these keys is
# enough. fcitx5 later rewrites the files in full, comments included.
#
# Only values that differ from fcitx5's defaults are listed (yyc-mba's).
# A list of keys is a Python list; [] clears the default keys (written as
# `Key=`, which fcitx5 reads as an empty list; a missing key means the default).

import json
import os
import subprocess
import sys
import tempfile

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

# The input method group (`profile`). Its name is localized, so the current
# (first) group is used; a new one is called "Default".
GROUP_LAYOUT = 'us'
GROUP_IMS = ['keyboard-us', 'pinyin']
GROUP_DEFAULT_IM = 'pinyin'

# Not set, so fcitx5 uses its default.
MISSING = object()


# A list of keys is stored as {'0': key0, '1': key1, ...}; an empty one as ''.
def normalize(v):
    if isinstance(v, list):
        v = {str(i): k for i, k in enumerate(v)}
    if v == '' or v == {}:
        return {}
    return v


def show(v):
    if v is MISSING:
        return "not set (fcitx5's default)"
    v = normalize(v)
    if isinstance(v, dict):
        return '[' + ', '.join(v.values()) + ']'
    return repr(v)


def diff_config(name, want, have, path=()):
    diffs = []
    for k, w in want.items():
        h = have.get(k, MISSING) if isinstance(have, dict) else MISSING
        if isinstance(w, dict):
            diffs += diff_config(name, w, h if isinstance(h, dict) else {}, path + (k,))
        elif h is MISSING or normalize(w) != normalize(h):
            diffs.append((name, '/'.join(path + (k,)), show(h), show(w)))
    return diffs


def group_diff(group, default_im, layout, ims):
    if layout == GROUP_LAYOUT and ims == GROUP_IMS and default_im == GROUP_DEFAULT_IM:
        return []
    return [('profile', group, f'{layout}: {", ".join(ims)} (default {default_im})',
             f'{GROUP_LAYOUT}: {", ".join(GROUP_IMS)} (default {GROUP_DEFAULT_IM})')]


# --- D-Bus ---

def fcitx5_running():
    res = subprocess.run(['busctl', '--user', 'list', '--no-legend'],
                         capture_output=True, text=True)
    # An activatable name has PID `-`: D-Bus could start fcitx5, but it isn't running.
    for line in res.stdout.splitlines():
        name, _, rest = line.partition(' ')
        if name == 'org.fcitx.Fcitx5' and rest.split()[:1] != ['-']:
            return True
    return False


def controller(method, *args):
    cmd = ['busctl', '--user', '--json=short', 'call', 'org.fcitx.Fcitx5',
           '/controller', 'org.fcitx.Fcitx.Controller1', method, *args]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        sys.exit(f'{method} failed: {res.stderr.strip()}')
    return json.loads(res.stdout)['data'] if res.stdout.strip() else None


def from_dbus(v):
    if v['type'] == 'a{sv}':
        return {k: from_dbus(x) for k, x in v['data'].items()}
    return v['data']


def to_busctl(d):
    args = [str(len(d))]
    for k, v in d.items():
        if isinstance(v, dict):
            args += [k, 'a{sv}', *to_busctl(v)]
        else:
            args += [k, 's', v]
    return args


def merge(have, want):
    out = dict(have)
    for k, w in want.items():
        if isinstance(w, dict):
            out[k] = merge(have.get(k) or {}, w)
        else:
            w = normalize(w)
            out[k] = w if w != {} else ''
    return out


def run_dbus(apply):
    if not fcitx5_running():
        sys.exit('fcitx5 isn\'t running in this session; use --files to work on its files.')
    diffs = []
    for name, want in SETTINGS.items():
        uri = f'fcitx://config/{name}'
        have = from_dbus(controller('GetConfig', 's', uri)[0])
        diffs += diff_config(name, want, have)
        # Always set when applying, so fcitx5 (re)writes its file even if the
        # running values already match (e.g. after install.sh removed old copies).
        if apply:
            controller('SetConfig', 'sv', uri, 'a{sv}', *to_busctl(merge(have, want)))
    group = controller('CurrentInputMethodGroup')[0]
    info = controller('FullInputMethodGroupInfo', 's', group)
    # (name, default input method, default layout, ..., input methods)
    diffs += group_diff(group, info[1], info[2], [item[0] for item in info[4]])
    if apply:
        items = [x for im in GROUP_IMS for x in (im, '')]
        controller('SetInputMethodGroupInfo', 'ssa(ss)', group, GROUP_LAYOUT,
                   str(len(GROUP_IMS)), *items)
    return diffs


# --- Files (fcitx5's ini format, see fcitx-config/iniparser.cpp) ---

class Node:
    def __init__(self, value=None):
        self.value = value      # None: no `key=value` line of its own
        self.children = {}

    def child(self, key):
        return self.children.setdefault(key, Node())

    def find(self, path):
        node = self
        for k in path:
            node = node.children.get(k)
            if node is None:
                return None
        return node

    def to_python(self):
        if self.children:
            return {k: c.to_python() for k, c in self.children.items()}
        return self.value if self.value is not None else ''


ESCAPES = {'\\': '\\\\', '"': '\\"', '\n': '\\n', '\f': '\\f', '\r': '\\r',
           '\t': '\\t', '\v': '\\v'}


def escape(v):
    if not any(c in v for c in '\f\r\t\v "\\\n'):
        return v
    return '"' + ''.join(ESCAPES.get(c, c) for c in v) + '"'


def unescape(v):
    if len(v) < 2 or v[0] != '"' or v[-1] != '"':
        return v
    rev = {e[1]: c for c, e in ESCAPES.items()}
    out = []
    it = iter(v[1:-1])
    for c in it:
        out.append(rev.get(next(it, ''), '') if c == '\\' else c)
    return ''.join(out)


def config_dir():
    base = os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config')
    return os.path.join(base, 'fcitx5')


def file_for(name):
    if name == 'global':
        return os.path.join(config_dir(), 'config')
    return os.path.join(config_dir(), 'conf', name.split('/', 1)[1] + '.conf')


def read_ini(path):
    root = Node()
    if not os.path.exists(path):
        return root
    section = []
    for line in open(path, encoding='utf-8'):
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if line.startswith('[') and line.endswith(']'):
            section = [p for p in line[1:-1].split('/') if p]
            continue
        key, sep, value = line.partition('=')
        if not sep:
            continue
        node = root
        for k in section + key.split('/'):
            node = node.child(k)
        node.value = unescape(value)
    return root


def write_ini(path, root):
    lines = []

    def emit(node, path):
        valued = [(k, c) for k, c in node.children.items() if c.value is not None]
        if valued and path:
            lines.append(f'[{"/".join(path)}]')
        lines.extend(f'{k}={escape(c.value)}' for k, c in valued)
        if valued:
            lines.append('')
        for k, c in node.children.items():
            if c.children:
                emit(c, path + [k])

    emit(root, [])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix='.fcitx5-settings.')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines))
    os.replace(tmp, path)


def set_value(root, path, value):
    node = root
    for k in path:
        node = node.child(k)
    node.children = {}
    if isinstance(value, list):
        node.value = None if value else ''
        for i, v in enumerate(value):
            node.children[str(i)] = Node(v)
    else:
        node.value = value


def leaves(want, path=()):
    for k, w in want.items():
        if isinstance(w, dict):
            yield from leaves(w, path + (k,))
        else:
            yield path + (k,), w


def profile_group(root, create):
    groups = root.find(['Groups'])
    order = root.find(['GroupOrder', '0'])
    first = order.value if order is not None else None
    if groups is not None and groups.children:
        for g in groups.children.values():
            name = g.find(['Name'])
            if name is not None and name.value == first:
                return g
        return next(iter(groups.children.values()))
    if not create:
        return None
    group = root.child('Groups').child('0')
    group.child('Name').value = 'Default'
    root.child('GroupOrder').child('0').value = 'Default'
    return group


def run_files(apply):
    if apply and fcitx5_running():
        sys.exit('fcitx5 is running in this session and would overwrite its files; '
                 'apply without --files.')
    diffs = []
    for name, want in SETTINGS.items():
        path = file_for(name)
        root = read_ini(path)
        diffs += diff_config(name, want, root.to_python())
        if apply:
            for keys, value in leaves(want):
                set_value(root, keys, value)
            write_ini(path, root)
    path = os.path.join(config_dir(), 'profile')
    root = read_ini(path)
    group = profile_group(root, create=apply)
    if group is None:
        diffs += group_diff('(none)', '', '', [])
    else:
        get = lambda *p: (group.find(list(p)) or Node('')).value or ''
        items = group.find(['Items'])
        ims = [get('Items', k, 'Name') for k in (items.children if items else {})]
        diffs += group_diff(get('Name'), get('DefaultIM'), get('Default Layout'), ims)
    if apply:
        group.child('Default Layout').value = GROUP_LAYOUT
        group.child('DefaultIM').value = GROUP_DEFAULT_IM
        group.child('Items').children = {}
        for i, im in enumerate(GROUP_IMS):
            group.child('Items').child(str(i)).child('Name').value = im
        write_ini(path, root)
    return diffs


def main():
    args = sys.argv[1:]
    files = '--files' in args
    if files:
        args.remove('--files')
    if len(args) != 1 or args[0] not in ('check', 'apply'):
        sys.exit(f'Usage: {sys.argv[0]} [--files] check|apply')
    apply = args[0] == 'apply'
    diffs = run_files(apply) if files else run_dbus(apply)
    for name, key, have, want in diffs:
        print(f'{name} {key}\n    have: {have}\n    want: {want}')
    if not apply and diffs:
        print(f'{len(diffs)} difference(s)', file=sys.stderr)
        sys.exit(1)


main()
