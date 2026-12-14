#!/bin/sh
# The network card: boots the OS kernel with an e1000e on QEMU's user
# network (the host at 10.0.2.2), then the older e1000, which has no MSI
# and interrupts by its PCI pin, through the IO-APIC. With each: DHCP sets it up; busybox wget fetches a page
# and 8 MiB from an HTTP server on the host (Python's), which must arrive
# as the host has them; inet fetches the page over a socket of its own;
# nslookup asks QEMU's DNS for localhost; and a port of the host's,
# forwarded to busybox httpd in the guest, serves a page and 4 MiB to curl
# on the host. Needs build/os.bin, build/root with busybox and inet
# (user/build.sh), python3 and curl.
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
server=
trap '[ -n "$server" ] && kill "$server"; rm -rf "$work"' EXIT
free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
mkdir -p "$work/www"
printf '<p>from the host</p>\n' > "$work/www/index.html"
head -c 8388608 /dev/urandom > "$work/www/big.bin"
big=$(sha256sum < "$work/www/big.bin" | cut -c1-64)
port=$(free_port)
python3 -m http.server --bind 127.0.0.1 "$port" --directory "$work/www" > "$work/server.log" 2>&1 &
server=$!
status=0
for nic in e1000e e1000; do
    fwd=$(free_port)
    out=$work/out-$nic
    {
    sleep 4
    for line in \
        'ash' \
        "wget -q -O - http://10.0.2.2:$port/" \
        "wget -q -O /tmp/big.bin http://10.0.2.2:$port/big.bin; sha256sum /tmp/big.bin" \
        "inet 10.0.2.2:$port" \
        'nslookup localhost 10.0.2.3 | grep -c 127.0.0.1' \
        'resolve localhost' \
        'mkdir -p /www; echo "<p>from the guest</p>" > /www/index.html; httpd -p 8000 -h /www' \
        'dd if=/dev/urandom of=/www/r.bin bs=1024 count=4096 2>/dev/null; sha256sum /www/r.bin'
    do
        printf '%s\n' "$line"
        sleep 2
    done
    sleep 2
    printf 'guest page: %s\n' "$(curl -s -m 10 "http://127.0.0.1:$fwd/")" >> "$work/host-$nic"
    printf 'guest file: %s\n' "$(curl -s -m 30 "http://127.0.0.1:$fwd/r.bin" | sha256sum | cut -c1-64)" >> "$work/host-$nic"
    printf '%s\n' 'exit' 'exit' 'halt'
    sleep 2
    } |
        NIC=$nic HOSTFWD="tcp:127.0.0.1:$fwd-:8000" timeout 90 ./os-run.sh 2>&1 | tr -d '\r' > "$out"
    check() {
        if grep -aqF -- "$1" "$out" "$work/host-$nic"; then printf 'ok    net %s: %s\n' "$nic" "$1"
        else printf 'FAIL  net %s: %s\n' "$nic" "$1"; status=1; fi
    }
    if [ $nic = e1000e ]; then check 'net: e1000 52:54:00:12:34:56, by MSI'; else check 'net: e1000 52:54:00:12:34:56, by IRQ 11;'; fi
    check 'net: 10.0.2.15/24 via 10.0.2.2, DNS 10.0.2.3'
    check '<p>from the host</p>'
    check "$big  /tmp/big.bin"
    if grep -aqE 'inet: fetch: [1-9][0-9]+ bytes, sum [0-9a-f]{8}$' "$out"; then printf 'ok    net %s: inet fetches it\n' "$nic"
    else printf 'FAIL  net %s: inet fetches it\n' "$nic"; status=1; fi
    check_line=$(grep -A1 'nslookup localhost' "$out" | tail -1)
    if [ "$check_line" -ge 1 ] 2>/dev/null; then printf 'ok    net %s: DNS: localhost\n' "$nic"
    else printf 'FAIL  net %s: DNS: localhost\n' "$nic"; status=1; fi
    check 'ifaddr: lo 127.0.0.1'                           # glibc's getifaddrs, by netlink
    check 'ifaddr: eth0 10.0.2.15'
    check 'resolve: localhost 127.0.0.1'                    # getaddrinfo, AI_ADDRCONFIG asking netlink
    check 'guest page: <p>from the guest</p>'
    guest=$(grep -aoE '^[0-9a-f]{64}  /www/r.bin' "$out" | cut -c1-64)
    if [ -n "$guest" ] && grep -qF "guest file: $guest" "$work/host-$nic"; then printf 'ok    net %s: 4 MiB from the guest to the host\n' "$nic"
    else printf 'FAIL  net %s: 4 MiB from the guest to the host\n' "$nic"; status=1; fi
    [ $status = 0 ] || { echo "--- transcript ($nic)"; cat "$out" "$work/host-$nic"; }
done
exit $status
