#!/bin/sh

# The directories must exist when xdg-user-dirs-update runs at login,
# otherwise it resets them to $HOME.
link_home user-dirs.dirs .config/user-dirs.dirs
if test "$profile" = vm; then
    # Documents/Pictures are links to the host's shared folders, which may not
    # be mounted yet at login. Don't let xdg-user-dirs-update reset them.
    link_home user-dirs.conf .config/user-dirs.conf
fi
