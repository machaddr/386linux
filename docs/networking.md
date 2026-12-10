# Bring up Ethernet

Connect the cable and run `ip -br link`. If the adapter is missing,
check whether its driver needs to be loaded. Replace `eth0` below with
the interface name reported on your machine.

```sh
ip link set eth0 up
dhcpcd -4 -w -t 30 eth0
ip -4 -br address show dev eth0
ip route
cat /etc/resolv.conf
```

A successful lease gives the interface an address and usually installs a
default route and DNS settings. dhcpcd keeps running to renew the lease.
Use `dhcpcd -k eth0` to release it. On a 16 MiB machine, leave swap on.
In tests, a guest with an active lease and swap disabled ran out of RAM
when starting interactive `top`.

If the interface has no address, check the link and driver with
`ethtool eth0` and `ethtool -i eth0`. Use `ip -s link show dev eth0`
for traffic counters. If the route is present and name lookups fail,
check `/etc/resolv.conf` and try `drill example.org A`. Use
`ss -lntu` to list listening sockets and `nstat -az` for IP counters.

## Connect and copy files

- Use `ssh user@host` or `sftp user@host` to connect with OpenSSH.
  Confirm the server key fingerprint with its administrator on first use.
- Use `scp file user@host:directory/` for a file or
  `rsync -a source/ user@host:destination/` for a tree. The remote host
  also needs rsync for the second command.
- Dropbear supplies `dbclient` and `dbscp` alongside OpenSSH.
  `dropbearkey` generates keys and `dropbearconvert` converts them.
  The image ships the OpenSSH server but leaves it stopped and has no
  generated host keys.
- Use `curl -fLO https://example.org/file` or `wget https://example.org/file`
  for HTTPS. GNU Inetutils provides `ftp` for older servers.

The image also includes tcpdump, Nmap, Ncat, Nping, MTR, fping, iperf2/3,
IPcalc, WHOIS, socat, picocom and LFTP. The pinned IANA databases supply
`/etc/protocols` and `/etc/services` for protocol and service lookups.

## HTTPS and IRC

Set the system clock before opening a TLS connection. curl, Wget and Lynx
use the CA bundle at `/etc/ssl/cert.pem`. If a server uses a private CA,
pass `--cacert FILE` to curl or `--ca-certificate=FILE` to Wget.
Maintainers refresh the bundle by updating the `curl-ca-bundle` pin and
its digest. The bundle is published at https://curl.se/docs/caextract.html.

Lynx uses LibreSSL to verify IP addresses and DNS names against the
certificate and rejects errors by default. The guest tests include an
unknown CA, name mismatches, conflicting SAN and Common Name fields, and
an unreadable CA file.

The Irssi preset uses verified TLS on `irc.libera.chat:6697` with a
minimum of TLS 1.2. Set a nickname, connect and join channels yourself.
Use the real hostname and keep certificate verification enabled. For
a private CA, set `tls_cafile` in the server entry. TLS protects the
connection to the IRC server. The server still handles the messages.
