"""Exercise Irssi against loopback only, with trusted and untrusted TLS."""
import os
import fcntl
import pathlib
import pty
import select
import socket
import ssl
import subprocess
import struct
import tempfile
import threading
import termios
import time

timeout = float(os.environ.get("IRC_TLS_TIMEOUT", "180"))

with tempfile.TemporaryDirectory(prefix="386linux-irc-") as temporary:
    root = pathlib.Path(temporary)
    config = root / "openssl.cnf"
    config.write_text("[req]\ndistinguished_name=dn\nx509_extensions=x\n[dn]\n"
                      "[x]\nsubjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=critical,CA:TRUE\n")
    subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(root / "key")], check=True)
    subprocess.run(["openssl", "req", "-new", "-x509", "-sha256", "-days", "2", "-key", str(root / "key"),
                    "-subj", "/CN=localhost", "-config", str(config), "-out", str(root / "cert")], check=True)
    for trusted in (True, False):
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = context.maximum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(root / "cert", root / "key")
        received, errors, stages = [], [], []
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(timeout)
            port = listener.getsockname()[1]

            def serve():
                try:
                    connection, _ = listener.accept()
                    stages.append("accepted")
                    connection.settimeout(timeout)
                    with context.wrap_socket(connection, server_side=True) as connection:
                        stages.append("handshake-complete")
                        connection.settimeout(timeout)
                        data = b""
                        while b"USER " not in data or b"NICK " not in data:
                            chunk = connection.recv(4096)
                            if not chunk:
                                break
                            data += chunk
                            # Finish capability negotiation before registration.
                            if b"CAP LS" in chunk:
                                connection.sendall(b":localhost CAP * LS :\r\n")
                        received.append(data)
                        connection.sendall(b":localhost 001 qa386 :loopback-tls-ok\r\n")
                except (OSError, ssl.SSLError) as error:
                    errors.append(str(error))

            worker = threading.Thread(target=serve, daemon=True)
            worker.start()
            home = root / ("trusted" if trusted else "untrusted")
            home.mkdir()
            cafile = f'tls_cafile = "{root / "cert"}";' if trusted else ""
            (home / "config").write_text(
                'servers = ({ address = "localhost"; port = %d; use_tls = "yes"; '
                'tls_verify = "yes"; %s autoconnect = "yes"; });\n'
                'settings = { core = { nick = "qa386"; user_name = "qa"; real_name = "loopback QA"; }; };\n' % (port, cafile))
            master, slave = pty.openpty()
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 25, 80, 0, 0))
            process = subprocess.Popen(["irssi", "--home", str(home)], stdin=slave, stdout=slave, stderr=slave,
                                       env={**os.environ, "TERM": "linux"}, start_new_session=True)
            os.close(slave)
            output = b""
            try:
                deadline = time.monotonic() + timeout
                while time.monotonic() < deadline and worker.is_alive():
                    if select.select([master], [], [], 0.2)[0]:
                        output += os.read(master, 8192)
                worker.join(timeout=1)
                while select.select([master], [], [], 0.1)[0]:
                    output += os.read(master, 8192)
                memory = "\n".join(line for line in pathlib.Path("/proc/meminfo").read_text().splitlines()
                                   if line.startswith(("MemAvailable:", "SwapFree:")))
                print("IRSSI-TLS-STATE", trusted, stages, memory, flush=True)
                if trusted:
                    assert received and b"NICK " in received[0] and b"USER " in received[0] and b"qa386" in received[0], (received, errors, stages, output)
                else:
                    # Irssi verifies the peer after the TLS handshake. It may
                    # close without sending an alert or any IRC registration.
                    assert not any(received), (received, errors, stages, output)
                    assert b"Could not verify TLS servers certificate" in output and b"self signed certificate" in output, (errors, stages, output)
                os.write(master, b"/quit\r")
                process.wait(timeout=timeout)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                os.close(master)
        print("IRSSI-TLS-TRUST-PASS" if trusted else "IRSSI-TLS-REJECTION-PASS", flush=True)
