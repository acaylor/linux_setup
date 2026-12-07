#!/bin/bash
sudo install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg | sudo install -m 0644 /dev/stdin /etc/apt/keyrings/rex-archive-keyring.gpg
printf 'Types: deb\nURIs: https://pkgs.superlogical.com/rex/apt\nSuites: stable\nComponents: main\nSigned-By: /etc/apt/keyrings/rex-archive-keyring.gpg\n' | sudo install -m 0644 /dev/stdin /etc/apt/sources.list.d/rex.sources
printf 'Package: rex\nPin: origin pkgs.superlogical.com\nPin-Priority: 1001\n' | sudo install -m 0644 /dev/stdin /etc/apt/preferences.d/rex
sudo apt-get update && sudo apt-get install --allow-downgrades rex
