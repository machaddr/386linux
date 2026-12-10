#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
export LC_ALL=C
work=$(mktemp -d /root/386linux-network.XXXXXXXX)
sshd_pid= tls_pid= other_pid=
cleanup() {
    status=$?
    trap - EXIT HUP INT TERM
    if test "$status" != 0; then
        for log in "$work"/*.log "$work"/*.err; do
            test ! -f "$log" || { printf '\n%s\n' "$log"; tail -60 "$log"; }
        done
    fi
    test -z "$sshd_pid" || kill "$sshd_pid" 2>/dev/null || :
    test -z "$tls_pid" || kill "$tls_pid" 2>/dev/null || :
    test -z "$other_pid" || kill "$other_pid" 2>/dev/null || :
    test ! -f "$work/shadow.saved" || cp "$work/shadow.saved" /etc/shadow
    rm -rf "$work"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
cd "$work"
ip link set lo up
# The release locks root's account. In this disposable guest only, permit
# public-key authentication during the loopback test and restore the lock.
cp /etc/shadow shadow.saved
sed -i 's/^root:!:/root:*:/' /etc/shadow
ssh-keygen -q -t ed25519 -N '' -f host
ssh-keygen -q -t ed25519 -N '' -f user
cp user.pub authorized_keys
chmod 600 authorized_keys
cat >sshd.conf <<EOF
Port 42222
ListenAddress 127.0.0.1
HostKey $work/host
PidFile $work/sshd.pid
AuthorizedKeysFile $work/authorized_keys
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
LogLevel DEBUG3
Subsystem sftp internal-sftp
EOF
/usr/sbin/sshd -t -f "$work/sshd.conf"
/usr/sbin/sshd -D -e -f "$work/sshd.conf" >sshd.log 2>&1 &
sshd_pid=$!
read -r type key rest <host.pub
printf '[127.0.0.1]:42222 %s %s\n' "$type" "$key" >known_hosts
for i in 1 2 3 4 5; do
    ssh -p 42222 -i user -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \
        -o UserKnownHostsFile="$work/known_hosts" 127.0.0.1 'echo ssh-386' >ssh.out && break
    sleep 1
done
grep -qx ssh-386 ssh.out
printf 'SFTP-386\n' >upload
printf 'put upload %s/remote\nget %s/remote download\nquit\n' "$work" "$work" >batch
sftp -b batch -P 42222 -i user -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$work/known_hosts" 127.0.0.1
cmp upload download
grep -F 'attaching seccomp filter program' sshd.log
! grep -F 'prctl(PR_SET_SECCOMP):' sshd.log
nmap -sT -Pn -p42222 127.0.0.1 | grep '42222/tcp open'
kill "$sshd_pid"; wait "$sshd_pid" || :; sshd_pid=
timeout 20 tcpdump -i lo -c 2 -w loopback.pcap icmp >capture.log 2>&1 &
other_pid=$!
sleep 1
fping -c 1 -t 1000 127.0.0.1
wait "$other_pid"; other_pid=
tcpdump -nn -r loopback.pcap | grep 'ICMP echo'
mtr -r -n -c 1 -i 0.1 -m 1 127.0.0.1 | grep 127.0.0.1
nping --icmp --count 1 127.0.0.1 | grep 'Rcvd: 1'
printf 'relay-386\n' >relay.expected
timeout 20 ncat --listen 127.0.0.1 42003 --send-only <relay.expected >ncat.log 2>&1 &
other_pid=$!
sleep 1
ncat --recv-only 127.0.0.1 42003 >relay.actual
wait "$other_pid"; other_pid=
cmp relay.expected relay.actual
timeout 20 socat -u TCP4-LISTEN:42004,bind=127.0.0.1,reuseaddr OPEN:socat.actual,creat,trunc >socat.log 2>&1 &
other_pid=$!
sleep 1
socat -u - TCP4:127.0.0.1:42004 <relay.expected
wait "$other_pid"; other_pid=
cmp relay.expected socat.actual
timeout 20 ncat --listen 127.0.0.1 42005 --sh-exec 'IFS= read -r query; printf "WHOIS-386\n"' >whois-server.log 2>&1 &
other_pid=$!
sleep 1
whois -h 127.0.0.1 -p 42005 192.0.2.1 | grep WHOIS-386
wait "$other_pid"; other_pid=
timeout 20 iperf -s -B 127.0.0.1 -p 42001 >iperf-server.log 2>&1 &
other_pid=$!
sleep 1
iperf -c 127.0.0.1 -p 42001 -n 1024 | grep connected
kill "$other_pid"; wait "$other_pid" || :; other_pid=
timeout 20 iperf3 -s -1 -B 127.0.0.1 -p 42002 >iperf3-server.log 2>&1 &
other_pid=$!
sleep 1
iperf3 -c 127.0.0.1 -p 42002 -n 1024 -J >iperf3.json
jq -e '.end.sum_sent.bytes >= 1024' iperf3.json
wait "$other_pid"; other_pid=
printf '%s\n' '[req]' 'distinguished_name=dn' 'x509_extensions=extensions' '[dn]' \
    '[extensions]' 'subjectAltName=DNS:localhost,IP:127.0.0.1' 'basicConstraints=critical,CA:TRUE' >cert.conf
openssl ecparam -name prime256v1 -genkey -noout -out key.pem
openssl req -new -x509 -sha256 -days 2 -key key.pem -subj /CN=localhost -config cert.conf -out cert.pem
printf 'Lynx-386\n' >expected
printf 'HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 9\r\n\r\nLynx-386\n' >probe.txt
openssl s_server -accept 43444 -HTTP -cert cert.pem -key key.pem </dev/null >tls.log 2>&1 &
tls_pid=$!
sleep 1
SSL_CERT_FILE="$work/cert.pem" lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://localhost:43444/probe.txt >lynx.out
grep 'Lynx-386' lynx.out
SSL_CERT_FILE="$work/cert.pem" lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://127.0.0.1:43444/probe.txt >lynx-ip.out
grep 'Lynx-386' lynx-ip.out
if lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://localhost:43444/probe.txt </dev/null >rejected.out 2>rejected.err; then
    echo 'Lynx accepted an untrusted certificate' >&2; exit 1
else
    test "$?" -eq 1
fi
grep -Ei 'certificate|SSL' rejected.out rejected.err
if SSL_CERT_FILE="$work/cert.pem" lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://386linux:43444/probe.txt </dev/null >mismatch.out 2>mismatch.err; then
    echo 'Lynx accepted a certificate for a different hostname' >&2; exit 1
else
    test "$?" -eq 1
fi
grep -Ei 'certificate|SSL' mismatch.out mismatch.err
if SSL_CERT_FILE="$work/missing.pem" lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://localhost:43444/probe.txt </dev/null >missing.out 2>missing.err; then
    echo 'Lynx ignored an unreadable CA file' >&2; exit 1
else
    test "$?" -eq 1
fi
grep -F 'Unable to load SSL CA certificate file' missing.err
lftp -e "set ssl:ca-file $work/cert.pem; get https://localhost:43444/probe.txt -o lftp.out; bye"
cmp expected lftp.out
kill "$tls_pid"; wait "$tls_pid" || :; tls_pid=
sed 's/subjectAltName=.*/subjectAltName=DNS:wrong.invalid/' cert.conf >wrong.conf
openssl req -new -x509 -sha256 -days 2 -key key.pem -subj /CN=localhost -config wrong.conf -out wrong.pem
openssl s_server -accept 43445 -HTTP -cert wrong.pem -key key.pem </dev/null >wrong-tls.log 2>&1 &
tls_pid=$!
sleep 1
if SSL_CERT_FILE="$work/wrong.pem" lynx -connect_timeout=10 -read_timeout=10 -dump -nolist https://localhost:43445/probe.txt </dev/null >san.out 2>san.err; then
    echo 'Lynx used the Common Name despite a conflicting DNS SAN' >&2; exit 1
else
    test "$?" -eq 1
fi
grep -Ei 'certificate|SSL' san.out san.err
kill "$tls_pid"; wait "$tls_pid" || :; tls_pid=
printf 'NETWORK-CLIENTS-PASS\n'
