#!/bin/sh

# OpenSSH agent (`systemctl --user enable ssh-agent.socket`) with ksshaskpass.
# Where gcr-4 is installed, also `systemctl --user mask gcr-ssh-agent.socket`:
# it may be enabled globally and sets SSH_AUTH_SOCK at login, overriding this.
link_home ssh-agent.conf .config/environment.d/ssh-agent.conf
