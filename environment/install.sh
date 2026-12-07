#!/bin/sh

# OpenSSH agent (`systemctl --user enable ssh-agent.socket`) with ksshaskpass
link_home ssh-agent.conf .config/environment.d/ssh-agent.conf
