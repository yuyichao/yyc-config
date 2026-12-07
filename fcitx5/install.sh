#!/bin/sh

# Install these while fcitx5 isn't running (logged out, like the KDE shortcuts).
# A running fcitx5 saves its in-memory settings over them, and reloading with
# `fcitx5-remote -r` afterwards didn't prevent that on the vm and a16.
# Most values here differ from fcitx5's defaults, e.g. pinyin PageSize 6 (7),
# PredictionSize 10 (49), no ForgetWord key, `[`/`]` for ChooseCharFromPhrase.
link_home config .config/fcitx5/config
link_home profile .config/fcitx5/profile
link_home conf/pinyin.conf .config/fcitx5/conf/pinyin.conf
link_home conf/punctuation.conf .config/fcitx5/conf/punctuation.conf
link_home conf/quickphrase.conf .config/fcitx5/conf/quickphrase.conf
