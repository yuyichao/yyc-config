#!/bin/sh

link_home user-dirs.dirs .config/user-dirs.dirs
# Don't let xdg-user-dirs-update rewrite user-dirs.dirs at login. It resets
# any directory that doesn't exist yet (e.g. links to SeaDrive or to a VM
# host's shared folders mounted later) to $HOME. The directories have to be
# created by hand instead.
link_home user-dirs.conf .config/user-dirs.conf
