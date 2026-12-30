#!/bin/bash
# Installs a virtual I2C bus, /dev/i2c-90, on a Raspberry Pi with a LIVI Link dongle
# on USB. The dongle's Apple authentication chip answers there at 0x10, as if it were
# on the board. Safe to run again: it updates what is there.
#
#   sudo bash install-virtual-i2c.sh              install or update, then test
#   sudo bash install-virtual-i2c.sh check        test only
#   sudo bash install-virtual-i2c.sh uninstall    remove it, put NavBridge's setting back
#
# NavBridge itself is not modified. Only its setting mfi_bus, in core.toml, is pointed
# at the virtual bus. Add --keep-navbridge-setting to leave that alone too.
set -euo pipefail

NAME=virtual-mfi-i2c
DEVICE=/dev/i2c-90
FOLDER=/usr/local/lib/$NAME
PROGRAM=$FOLDER/virtual_i2c.py
UNIT=/etc/systemd/system/$NAME.service
RULE=/etc/udev/rules.d/90-$NAME.rules
MODULES=/etc/modules-load.d/$NAME.conf
CORE_TOML=/opt/navbridge/config/core.toml
CORE=navbridge-core.service
PREVIOUS=$FOLDER/previous-mfi_bus

action=install setting=yes
for word in "$@"; do
  case $word in
    install|check|uninstall) action=$word ;;
    --keep-navbridge-setting) setting=no ;;
    *) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 2 ;;
  esac
done
[ "$(id -u)" = 0 ] || exec sudo -- bash "$0" "$@"

say() { echo "== $*"; }
fail() { echo "FAILED: $*" >&2; exit 1; }

# mfi_bus in core.toml's [carplay], without its quotes.
read_bus() {
  awk '/^[ \t]*\[/ { inside = /^[ \t]*\[carplay\]/ }
       inside && /^[ \t]*mfi_bus[ \t]*=/ { split($0, part, "\""); print part[2]; exit }' "$CORE_TOML"
}

# Writes it, and nothing else. An empty value takes the line out.
write_bus() {
  local new; new=$(mktemp)
  awk -v bus="$1" '
    function put() { if (!done && bus != "") print "mfi_bus = \"" bus "\""; done = 1 }
    /^[ \t]*\[/ { if (inside) put(); inside = /^[ \t]*\[carplay\]/ }
    inside && /^[ \t]*mfi_bus[ \t]*=/ { put(); next }
    { print }
    END { if (inside) put() }' "$CORE_TOML" > "$new"
  cat "$new" > "$CORE_TOML"   # keeps the file's owner and rights
  rm -f "$new"
}

# Points NavBridge at a bus and restarts it. Goes back if it does not start with that.
point_navbridge() {
  local bus=$1 before; before=$(mktemp)
  cp "$CORE_TOML" "$before"
  write_bus "$bus"
  if systemctl is-active --quiet "$CORE"; then
    say "restarting NavBridge, so that it reads its setting"
    systemctl restart "$CORE"
    sleep 4
    if ! systemctl is-active --quiet "$CORE"; then
      cat "$before" > "$CORE_TOML"; rm -f "$before"
      systemctl restart "$CORE" || true
      fail "NavBridge did not start with mfi_bus = \"$bus\": its setting is back as it was"
    fi
  fi
  rm -f "$before"
}

check() {
  local try
  for try in 1 2 3 4 5; do
    if python3 "$PROGRAM" check --count 1 >/dev/null 2>&1; then break; fi
    sleep 2
  done
  python3 "$PROGRAM" check
}

if [ "$action" = check ]; then
  [ -f "$PROGRAM" ] || fail "it is not installed"
  check
  exit
fi

if [ "$action" = uninstall ]; then
  if [ -f "$CORE_TOML" ] && [ -f "$PREVIOUS" ] && [ "$(read_bus)" = "$DEVICE" ]; then
    say "NavBridge's mfi_bus goes back to \"$(cat "$PREVIOUS")\""
    point_navbridge "$(cat "$PREVIOUS")"
  fi
  systemctl disable --now "$NAME.service" 2>/dev/null || true
  rm -f "$UNIT" "$RULE" "$MODULES"
  rm -rf "$FOLDER"
  systemctl daemon-reload
  udevadm control --reload
  say "removed"
  exit
fi

for tool in python3 openssl udevadm systemctl; do
  command -v "$tool" >/dev/null || fail "$tool is missing"
done
modprobe cuse || fail "this kernel has no CUSE module"
if [ -e "$DEVICE" ] && ! systemctl is-active --quiet "$NAME.service"; then
  fail "$DEVICE exists already and is not this script's"
fi
getent group i2c >/dev/null || fail "there is no i2c group: turn I2C on with raspi-config first"

say "writing the service"
install -d "$FOLDER"
cat > "$PROGRAM.new" <<'VIRTUAL_I2C_PY'
#!/usr/bin/env python3
"""A virtual I2C bus whose only device is the Apple authentication chip of a LIVI Link dongle.

serve   creates /dev/i2c-90 (through CUSE, a character device served by a program) and answers
        there at 0x10 as the chip does. The certificate and the signatures come from the dongle's
        real chip, over the dongle's USB network. Nothing here holds a key: without the dongle,
        the address does not answer, as on a board without the chip.
check   uses the device as NavBridge does, and checks signatures against the certificate.
"""
import argparse, errno, fcntl, glob, os, queue, socket, struct, subprocess, sys, tempfile, threading, time

BUS, ADDRESS = "i2c-90", 0x10
HOST, PORT, PRODUCT = "10.10.10.1", 5000, "LIVI Link"


def log(*words):
    print(*words, flush=True)


# --- The dongle -------------------------------------------------------------

class Refused(Exception):
    """The dongle answered that it could not do it."""


class Dongle:
    """The dongle's network service: certificate, signature, protocol version."""
    CERTIFICATE, SIGN, PROTOCOL = 1, 2, 3

    def __init__(self, host=HOST, port=PORT, interface=None):
        self.host, self.port, self.fixed = host, port, interface
        self.lock, self.seen, self.kept = threading.Lock(), None, {}

    def interface(self):
        """The network interface of the dongle, found by its USB product name. Asking only there
        keeps the requests from going to another 10.10.10.1 when the dongle is unplugged."""
        if self.fixed:
            return self.fixed
        for device in glob.glob("/sys/class/net/*/device"):
            try:
                with open(os.path.join(os.path.realpath(device), "..", "product")) as f:
                    if f.read().strip() == PRODUCT:
                        return device.split("/")[4]
            except OSError:
                pass
        return None

    def ask(self, operation, body=None):
        name = self.interface()
        try:
            if name is None:
                raise OSError(errno.ENODEV, "not plugged in")
            index = socket.if_nametoindex(name)
            with socket.socket() as s:
                s.settimeout(2)
                s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, name.encode() + b"\0")
                s.connect((self.host, self.port))
                s.settimeout(6)
                s.sendall(bytes([operation]) + (b"" if body is None else struct.pack(">H", len(body)) + body))
                status, size = struct.unpack(">BH", self.exactly(s, 3))
                data = self.exactly(s, size)
        except OSError as e:
            self.state(None, "the dongle does not answer: %s" % (e.strerror or e))
            raise OSError(errno.EREMOTEIO, "no answer from the dongle") from e
        self.state(index, "the dongle answers on %s" % name)
        if status:
            raise Refused("operation %d" % operation)
        return data

    @staticmethod
    def exactly(s, size):
        data = b""
        while len(data) < size:
            part = s.recv(size - len(data))
            if not part:
                raise OSError(errno.ECONNRESET, "connection closed")
            data += part
        return data

    def state(self, index, words):
        """Logs changes only, and forgets what an unplugged dongle said."""
        with self.lock:
            if index != self.seen:
                self.seen, self.kept = index, {}
                log(words)

    def protocol(self):
        """Always asked: it also tells whether the chip is there."""
        return self.ask(self.PROTOCOL)[0]

    def certificate(self):
        self.protocol()
        with self.lock:
            data = self.kept.get("certificate")
        if data is None:
            data = self.ask(self.CERTIFICATE)
            with self.lock:
                self.kept["certificate"] = data
        return data

    def sign(self, digest):
        return self.ask(self.SIGN, digest)


# --- The chip's registers ---------------------------------------------------

class Chip:
    """The chip as one open file sees it. Each has its own registers, so two sessions cannot mix
    up their challenges."""
    ERROR_CHALLENGE_LENGTH, ERROR_SIGNING = 0x04, 0x06
    SIGNED, FAILED = 0x10, 0x80

    def __init__(self, dongle):
        self.dongle, self.pointer = dongle, 0
        self.error, self.status = 0, 0
        self.challenge_length, self.challenge, self.signature = 0, b"", b""

    def present(self):
        self.dongle.protocol()

    def write(self, data):
        """A register's number, then what to write there, if anything."""
        if not data:
            return self.present()
        self.pointer, data = data[0], data[1:]
        if not data:
            if self.pointer < 0x10:
                self.present()
            return
        if self.pointer == 0x20:
            self.challenge_length, data = int.from_bytes(data[:2], "big"), data[2:]
            if data:
                self.challenge = data
        elif self.pointer == 0x21:
            self.challenge = data
        elif self.pointer == 0x10:
            self.control(data[0])

    def control(self, value):
        self.status, self.error, self.signature = 0, 0, b""
        if value != 1:
            return
        digest = self.challenge[:self.challenge_length]
        if not 1 <= self.challenge_length <= 128 or len(digest) != self.challenge_length:
            self.status, self.error = self.FAILED, self.ERROR_CHALLENGE_LENGTH
            return
        start = time.monotonic()
        try:
            self.signature = self.dongle.sign(digest)
            self.status = self.SIGNED
            log("signed a challenge of %d bytes in %.2f s" % (len(digest), time.monotonic() - start))
        except Refused:
            self.status, self.error = self.FAILED, self.ERROR_SIGNING
            log("the dongle did not sign a challenge of %d bytes" % len(digest))

    def read(self, size):
        """`size` bytes from the register last named, going on into the next ones."""
        p = self.pointer
        try:
            if p < 0x10:
                major = self.dongle.protocol()
                # The dongle tells the protocol only: the device version is the usual one for it.
                data = bytes([7 if major == 3 else 5, 1, major, 0, 0, 0, major, 0, self.error])
                data = data[p if p <= 4 else p + 3:]
            elif p == 0x10:
                data = bytes([self.status])
            elif p == 0x11:
                data = struct.pack(">H", len(self.signature)) + self.signature
            elif p == 0x12:
                data = self.signature
            elif p == 0x20:
                data = struct.pack(">H", self.challenge_length) + self.challenge
            elif p == 0x21:
                data = self.challenge
            elif p == 0x30:
                data = struct.pack(">H", len(self.dongle.certificate()))
            elif 0x31 <= p <= 0x3F:  # pages of 128 bytes
                data = self.dongle.certificate()[(p - 0x31) * 128:]
            else:
                data = b""
        except Refused:
            raise OSError(errno.EREMOTEIO, "the dongle refused")
        return data[:size].ljust(size, b"\xff")


# --- /dev/i2c-90 ------------------------------------------------------------

class Bus:
    """The kernel's side of the device: linux/fuse.h's CUSE messages, linux/i2c-dev.h's ioctls."""
    INIT, OPEN, READ, WRITE, RELEASE, INTERRUPT, IOCTL = 4096, 14, 15, 16, 18, 36, 39
    RETRY = 1 << 2
    # Plain I2C, and SMBus quick, byte, byte data, word data and I2C block transfers.
    FUNCTIONS = 0x00000001 | 0x007F0000 | 0x0C000000
    LARGEST = 8192

    def __init__(self, channel, dongle, name=BUS, address=ADDRESS):
        self.channel, self.dongle, self.name, self.address = channel, dongle, name, address
        self.files, self.next, self.lock = {}, 1, threading.Lock()
        self.jobs = queue.SimpleQueue()

    def run(self, ready):
        for _ in range(8):  # one slow signature must not hold up another file
            threading.Thread(target=self.work, daemon=True).start()
        while True:
            try:
                message = os.read(self.channel, 1 << 17)
            except OSError as e:
                if e.errno in (errno.EINTR, errno.EAGAIN, errno.ENOENT):
                    continue
                if e.errno == errno.ENODEV:
                    return
                raise
            if not message:
                return
            _, opcode, unique = struct.unpack_from("<IIQ", message)
            body = message[40:]
            if opcode == self.INIT:
                self.init(unique, body)
                ready()
            elif opcode != self.INTERRUPT:
                self.jobs.put((opcode, unique, body))

    def work(self):
        while True:
            opcode, unique, body = self.jobs.get()
            try:
                self.reply(unique, self.handle(opcode, body))
            except OSError as e:
                self.reply(unique, error=e.errno or errno.EIO)
            except Refused:
                self.reply(unique, error=errno.EREMOTEIO)
            except Exception as e:  # never leave a caller waiting
                log("error:", repr(e))
                self.reply(unique, error=errno.EIO)

    def reply(self, unique, data=b"", error=0):
        try:
            os.write(self.channel, struct.pack("<IiQ", 16 + len(data), -error, unique) + data)
        except OSError as e:
            if e.errno != errno.ENOENT:  # the caller gave up meanwhile
                log("reply:", e)

    def init(self, unique, body):
        major, minor = struct.unpack_from("<II", body)
        if major != 7:
            raise SystemExit("unknown CUSE version %d.%d" % (major, minor))
        answer = struct.pack("<8I40x", 7, min(minor, 31), 0, 1, self.LARGEST, self.LARGEST, 0, 0)
        self.reply(unique, answer + b"DEVNAME=" + self.name.encode() + b"\0")

    def handle(self, opcode, body):
        if opcode == self.OPEN:
            with self.lock:
                handle, self.next = self.next, self.next + 1
                self.files[handle] = {"address": None, "chip": Chip(self.dongle), "lock": threading.Lock()}
            return struct.pack("<QIi", handle, 1, 0)
        if opcode not in (self.READ, self.WRITE, self.RELEASE, self.IOCTL):
            raise OSError(errno.ENOSYS, "")
        handle = struct.unpack_from("<Q", body)[0]
        if opcode == self.RELEASE:
            with self.lock:
                self.files.pop(handle, None)
            return b""
        file = self.files[handle]
        with file["lock"]:
            if opcode == self.READ:
                size = struct.unpack_from("<I", body, 16)[0]
                return self.at(file, file["address"]).read(size)
            if opcode == self.WRITE:
                size = struct.unpack_from("<I", body, 16)[0]
                self.at(file, file["address"]).write(body[40:40 + size])
                return struct.pack("<II", size, 0)
            return self.ioctl(file, body)

    def at(self, file, address):
        """The chip, if `address` is its own: no other address answers."""
        if address != self.address:
            raise OSError(errno.EREMOTEIO, "")
        return file["chip"]

    # An ioctl's pointers are the caller's: the kernel is told what to copy, and asks again.

    def again(self, reads, writes=()):
        areas = b"".join(struct.pack("<QQ", *area) for area in (*reads, *writes))
        return struct.pack("<iIII", 0, self.RETRY, len(reads), len(writes)) + areas

    @staticmethod
    def done(data=b"", result=0):
        return struct.pack("<iIII", result, 0, 0, 0) + data

    def ioctl(self, file, body):
        _, _, command, arg, in_size, out_size = struct.unpack_from("<QIIQII", body)
        data = body[32:32 + in_size]
        if command in (0x0703, 0x0706):  # I2C_SLAVE, I2C_SLAVE_FORCE
            if arg > 0x7F:
                raise OSError(errno.EINVAL, "")
            file["address"] = arg
            return self.done()
        if command in (0x0701, 0x0702):  # I2C_RETRIES, I2C_TIMEOUT
            return self.done()
        if command in (0x0704, 0x0708):  # I2C_TENBIT, I2C_PEC: only off
            if arg:
                raise OSError(errno.EINVAL, "")
            return self.done()
        if command == 0x0705:  # I2C_FUNCS
            if out_size < 8:
                return self.again((), [(arg, 8)])
            return self.done(struct.pack("<Q", self.FUNCTIONS))
        if command == 0x0720:
            return self.smbus(file, arg, data, out_size)
        if command == 0x0707:
            return self.transfer(file, arg, data, out_size)
        raise OSError(errno.ENOTTY, "")

    def smbus(self, file, arg, data, out_size):  # I2C_SMBUS
        if len(data) < 16:
            return self.again([(arg, 16)])
        reading, command, kind, pointer = struct.unpack_from("<BB2xIQ", data)
        chip = self.at(file, file["address"])
        if kind == 0:  # quick
            chip.present()
            return self.done()
        if kind == 1 and not reading:
            chip.write(bytes([command]))
            return self.done()
        size = {1: 1, 2: 1, 3: 2, 8: 34}.get(kind)
        if size is None:
            raise OSError(errno.EOPNOTSUPP, "")
        takes = not reading or kind == 8  # a block read is given its length
        if len(data) < 16 + (size if takes else 0) or out_size < (size if reading else 0):
            return self.again([(arg, 16)] + ([(pointer, size)] if takes else []), [(pointer, size)] if reading else [])
        value = data[16:16 + size]
        if kind == 8:
            length = value[0]
            if not 1 <= length <= 32:
                raise OSError(errno.EINVAL, "")
        if not reading:
            chip.write(bytes([command]) + (value[1:1 + length] if kind == 8 else value))
            return self.done()
        if kind != 1:
            chip.write(bytes([command]))
        if kind == 8:
            return self.done((bytes([length]) + chip.read(length)).ljust(size, b"\0"))
        return self.done(chip.read(size))

    def transfer(self, file, arg, data, out_size):  # I2C_RDWR
        if len(data) < 16:
            return self.again([(arg, 16)])
        pointer, count = struct.unpack_from("<QI", data)
        if not 1 <= count <= 42:
            raise OSError(errno.EINVAL, "")
        table = [(arg, 16), (pointer, 16 * count)]
        if len(data) < 16 + 16 * count:
            return self.again(table)
        messages = [struct.unpack_from("<HHH2xQ", data, 16 + 16 * i) for i in range(count)]
        if any(flags & ~1 or size > self.LARGEST for _, flags, size, _ in messages):
            raise OSError(errno.EOPNOTSUPP, "")
        sent = [(buffer, size) for _, flags, size, buffer in messages if not flags and size]
        wanted = [(buffer, size) for _, flags, size, buffer in messages if flags and size]
        if len(data) < 16 + 16 * count + sum(s for _, s in sent) or out_size < sum(s for _, s in wanted):
            return self.again(table + sent, wanted)
        at, answer = 16 + 16 * count, b""
        for address, flags, size, _ in messages:
            chip = self.at(file, address)
            if flags:
                answer += chip.read(size)
            else:
                chip.write(data[at:at + size])
                at += size
        return self.done(answer, count)


def serve(options):
    channel = os.open("/dev/cuse", os.O_RDWR | os.O_CLOEXEC)
    dongle = Dongle()

    def ready():
        log("/dev/%s is up, the chip's address is 0x%02x" % (BUS, ADDRESS))
        target = os.environ.get("NOTIFY_SOCKET")
        if target:
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
                s.sendto(b"READY=1", "\0" + target[1:] if target[0] == "@" else target)
        threading.Thread(target=first_look, args=(dongle,), daemon=True).start()

    Bus(channel, dongle).run(ready)


def first_look(dongle):
    try:
        dongle.protocol()
    except OSError:
        log("no dongle yet: the address answers once it is plugged in")
    except Refused:
        log("the dongle is there, but its chip does not answer")


# --- Check, the way NavBridge does it ---------------------------------------

class Client:
    """NavBridge's I2cRegisters: name a register, read it in a transfer of its own, retry for 2 s."""

    def __init__(self, device, address):
        self.fd = os.open(device, os.O_RDWR | os.O_CLOEXEC)
        fcntl.ioctl(self.fd, 0x0703, address)

    def retry(self, transfer):
        end = time.monotonic() + 2
        while True:
            try:
                return transfer()
            except OSError:
                if time.monotonic() > end:
                    raise
                time.sleep(0.0005)

    def read(self, register, size):
        self.retry(lambda: os.write(self.fd, bytes([register])))
        data = self.retry(lambda: os.read(self.fd, size))
        if len(data) != size:
            raise OSError(errno.EIO, "read %d of %d bytes" % (len(data), size))
        return data

    def write(self, register, data):
        self.retry(lambda: os.write(self.fd, bytes([register]) + data))

    def certificate(self):
        return self.read(0x31, int.from_bytes(self.read(0x30, 2), "big"))

    def sign(self, digest):
        self.write(0x20, struct.pack(">H", len(digest)))
        self.write(0x21, digest)
        self.write(0x10, b"\x01")
        end = time.monotonic() + 3
        while True:
            time.sleep(0.01)
            if self.read(0x10, 1)[0] == 0x10:
                return self.read(0x12, int.from_bytes(self.read(0x11, 2), "big"))
            if time.monotonic() > end:
                raise OSError(errno.EIO, "not signed, error code 0x%02x" % self.read(0x05, 1)[0])


def openssl(*args, data=None):
    return subprocess.run(("openssl",) + args, input=data, capture_output=True)


def valid(folder, major, digest, signature):
    """Whether `signature` is the certificate's owner's, of `digest`."""
    extra = ["-pkeyopt", "digest:sha1"]
    if major == 3:  # ECDSA's raw r and s, as OpenSSL wants them
        numbers = [n.lstrip(b"\0") or b"\0" for n in (signature[:32], signature[32:])]
        numbers = [b"\0" + n if n[0] & 0x80 else n for n in numbers]
        body = b"".join(b"\x02" + bytes([len(n)]) + n for n in numbers)
        signature, extra = b"\x30" + bytes([len(body)]) + body, []
    for name, data in (("digest", digest), ("signature", signature)):
        with open(os.path.join(folder, name), "wb") as f:
            f.write(data)
    return openssl("pkeyutl", "-verify", "-pubin", "-inkey", os.path.join(folder, "key"), "-in", os.path.join(folder, "digest"),
                   "-sigfile", os.path.join(folder, "signature"), *extra).returncode == 0


def check(options):
    try:
        chip = Client(options.device, ADDRESS)
        version, major = chip.read(0x00, 1)[0], chip.read(0x02, 1)[0]
        certificate = chip.certificate()
    except OSError as e:
        raise SystemExit("NOT WORKING: no chip answers on %s at 0x%02x (%s)" % (options.device, ADDRESS, e.strerror))
    print("chip on %s at 0x%02x: protocol %d, certificate %d bytes" % (options.device, ADDRESS, major, len(certificate)))
    with tempfile.TemporaryDirectory() as folder:
        pem = openssl("pkcs7", "-inform", "DER", "-print_certs", data=certificate).stdout
        with open(os.path.join(folder, "key"), "wb") as f:
            f.write(openssl("x509", "-noout", "-pubkey", data=pem).stdout)
        good, slowest = 0, 0
        for _ in range(options.count):
            digest = os.urandom(32 if major == 3 else 20)
            start = time.monotonic()
            good += valid(folder, major, digest, chip.sign(digest))
            slowest = max(slowest, time.monotonic() - start)
    print("signatures: %d of %d valid, slowest %.2f s" % (good, options.count, slowest))
    if good != options.count:
        raise SystemExit("NOT WORKING")
    print("WORKING")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True)
    commands.add_parser("serve").set_defaults(run=serve)
    checking = commands.add_parser("check")
    checking.add_argument("--device", default="/dev/" + BUS)
    checking.add_argument("--count", type=int, default=5)
    checking.set_defaults(run=check)
    chosen = parser.parse_args()
    chosen.run(chosen)
VIRTUAL_I2C_PY
chmod 644 "$PROGRAM.new"
mv "$PROGRAM.new" "$PROGRAM"

echo cuse > "$MODULES"
cat > "$RULE" <<'RULES'
# The virtual I2C bus is open to the i2c group, as the real ones are.
SUBSYSTEM=="cuse", KERNEL=="i2c-90", GROUP="i2c", MODE="0660"
RULES
cat > "$UNIT" <<UNITFILE
[Unit]
Description=Virtual I2C bus with the LIVI Link dongle's authentication chip ($DEVICE)
After=systemd-modules-load.service systemd-udevd.service
Before=$CORE
StartLimitIntervalSec=0

[Service]
Type=notify
ExecStart=/usr/bin/python3 -I -B $PROGRAM serve
ExecStartPost=/usr/bin/udevadm wait --timeout=10 $DEVICE
Restart=always
RestartSec=2
# Root only opens /dev/cuse. It keeps no other power.
CapabilityBoundingSet=
NoNewPrivileges=yes
DevicePolicy=closed
DeviceAllow=/dev/cuse rw
RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
MemoryDenyWriteExecute=yes

[Install]
WantedBy=multi-user.target
UNITFILE

say "starting it, now and at every boot"
udevadm control --reload
systemctl daemon-reload
systemctl enable --quiet "$NAME.service"
systemctl restart "$NAME.service" || { journalctl -u "$NAME" -n 20 --no-pager; fail "the service does not start"; }
ls -l "$DEVICE"

if [ "$setting" = yes ] && [ -f "$CORE_TOML" ]; then
  if ! grep -qE '^[[:space:]]*\[carplay\]' "$CORE_TOML"; then
    say "core.toml has no [carplay] section: NavBridge's setting is left alone"
  elif [ "$(read_bus)" = "$DEVICE" ]; then
    say "NavBridge uses $DEVICE already"
  else
    read_bus > "$PREVIOUS"
    say "NavBridge's mfi_bus goes from \"$(cat "$PREVIOUS")\" to \"$DEVICE\""
    point_navbridge "$DEVICE"
  fi
fi

say "testing: certificate, then 5 signatures (about 10 seconds)"
if check; then
  say "done"
else
  echo
  echo "The virtual bus is installed, but the chip does not answer. Is the LIVI Link dongle"
  echo "plugged in? Once it is, run: sudo bash $0 check"
  exit 1
fi
