#!/usr/bin/env bash

set -e

apt-get update
apt-get install -y bluez bluez-tools bluetooth firmware-bluetooth linux-firmware
modprobe btusb
modprobe bluetooth
systemctl enable bluetooth
systemctl restart bluetooth
sleep 2
hciconfig hci0 up
systemctl status bluetooth
