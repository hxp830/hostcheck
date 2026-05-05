# hostcheck

MQTT health check installation script.

## Install

Use `curl` to download and run the installer:

```bash
curl -f -s -S -L https://raw.githubusercontent.com/hxp830/hostcheck/main/install-mqtt-healthcheck.sh -o /tmp/install.sh && sudo bash /tmp/install.sh
```

## Bluetooth Setup

Run the following commands to install and start Bluetooth support:

```bash
apt-get update && \
apt-get install -y bluez bluez-tools bluetooth firmware-bluetooth linux-firmware && \
modprobe btusb && \
modprobe bluetooth && \
systemctl enable bluetooth && \
systemctl restart bluetooth && \
sleep 2 && \
hciconfig hci0 up && \
systemctl status bluetooth
```
