#!/system/bin/sh
# Magisk service.d script: drop all inbound traffic on wifi; everything else (adb, web UI, FTP) only via the tunnel.

LOG=/data/adb/lockdown.log
echo "=== Lockdown started at $(date) ===" > $LOG

while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 1; done
echo "Boot completed, waiting for network..." >> $LOG
sleep 20

# WireGuard's server port, read from the tunnel config. Replies to the handshake are normally ESTABLISHED, but a
# server answering from a different address than the one dialled (a router replies from its LAN address when a frame
# at home dials its public IP) looks NEW to conntrack and would be dropped. Only WireGuard listens for these.
PORT=$(sed -n 's/^Endpoint *= *.*:\([0-9]*\)$/\1/p' /data/data/com.wireguard.android/files/*.conf | head -1)

# Rules are inserted in reverse order, since -I inserts at the top
echo "Applying firewall rules (WireGuard port ${PORT:-none})..." >> $LOG
iptables -I INPUT -i wlan0 -j DROP
iptables -I INPUT -i wlan0 -m state --state ESTABLISHED,RELATED -j ACCEPT
[ -n "$PORT" ] && iptables -I INPUT -i wlan0 -p udp --sport "$PORT" -j ACCEPT
iptables -I INPUT -i tun0 -j ACCEPT
iptables -I INPUT -i lo -j ACCEPT

echo "=== Lockdown complete at $(date) ===" >> $LOG
iptables -L INPUT -n -v | head -20 >> $LOG
