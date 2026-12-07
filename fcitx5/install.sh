#!/bin/sh

# fcitx5 rewrites these on exit; reload with `fcitx5-remote -r` after installing
link_home config .config/fcitx5/config
link_home profile .config/fcitx5/profile
link_home conf/pinyin.conf .config/fcitx5/conf/pinyin.conf
link_home conf/punctuation.conf .config/fcitx5/conf/punctuation.conf
link_home conf/quickphrase.conf .config/fcitx5/conf/quickphrase.conf
