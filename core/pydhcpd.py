#!/usr/bin/env python3
# pydhcpd -- Python DHCP Daemon
# FILE: core/pydhcpd.py

import os
import sys
import fcntl
import socket
import errno
import struct
import ctypes
import time
import re
import signal
import logging
import threading
import subprocess
import ipaddress
import collections
import itertools
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import pwd
import grp
import atexit
import tempfile

# =============================================================================
# PATHS
# =============================================================================

BASE_DIR = "/etc/pydhcp"
PYDHCP_ENV = os.path.join(BASE_DIR, "pydhcp.env")
CONF_FILE = os.path.join(BASE_DIR, "core", "pydhcpd.conf")
LEASES_FILE = os.path.join(BASE_DIR, "core", "pydhcpd.leases")
# Fixed, not configurable -- see README, Fixed values.
PID_FILE = "/run/pydhcp/pydhcpd.pid"
# Fixed, not configurable -- see README, Fixed values.
LOG_FILE = "/var/log/pydhcp.log"

# =============================================================================
# LOGGING
# =============================================================================

_TEST_MODE = len(sys.argv) > 1 and sys.argv[1] in ("-t", "--test")

_log_handlers = [logging.StreamHandler(sys.stdout)]
if not _TEST_MODE:
    try:
        _log_handlers.insert(0, logging.FileHandler(LOG_FILE))
    except OSError as e:
        _ts = time.strftime('%Y-%m-%d %H:%M:%S')
        sys.stderr.write(
            f"{_ts} WARNING: [1/2] cannot open {LOG_FILE}\n"
            f"{_ts} WARNING: [2/2] logging to stdout only -alert\n")


class _LogFormatter(logging.Formatter):
    def format(self, record):
        text = super().format(record)
        continuation = getattr(record, "continuation", None)
        if continuation:
            text += (f"\n{self.formatTime(record, self.datefmt)} "
                     f"{record.levelname}: {continuation}")
        return text


for _handler in _log_handlers:
    _handler.setFormatter(_LogFormatter(
        "%(asctime)s %(levelname)s: %(message)s", "%Y-%m-%d %H:%M:%S"))


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s: %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
    handlers=_log_handlers,
)
log = logging.getLogger("pydhcpd")


def _log_client_message(kind, mac, hostname):
    message = f"{kind} {mac} {hostname}"
    if len(message) + 26 > 80:
        log.info("[1/2] %s", hostname,
                 extra={"continuation": f"[2/2] {kind} {mac}"})
    else:
        log.info("%s", message)

# =============================================================================
# DHCP CONSTANTS
# =============================================================================


DHCP_SERVER_PORT = 67
DHCP_CLIENT_PORT = 68
BROADCAST_ADDR = "255.255.255.255"
DHCP_MAGIC = b"\x63\x82\x53\x63"
ETH_P_IP = 0x0800

# SO_ATTACH_FILTER is 26 on every Linux architecture; fall back if the
# running socket module does not expose the constant.
SO_ATTACH_FILTER = getattr(socket, "SO_ATTACH_FILTER", 26)

# Classic BPF program equivalent to "ip and udp and dst port 67",
# compiled for DLT_EN10MB (Ethernet II framing, no VLAN tag).
# Drops every non-DHCP packet in-kernel before it reaches userspace.
_BPF_DHCP = [
    (0x28, 0, 0, 0x0000000c),  # (0) ldh  [12]            ; A = ethertype
    (0x15, 0, 8, 0x00000800),  # (1) jeq  #0x800  jf ->10 ; not IPv4 -> drop
    (0x30, 0, 0, 0x00000017),  # (2) ldb  [23]            ; A = IP proto (14+9)
    (0x15, 0, 6, 0x00000011),  # (3) jeq  #17     jf ->10 ; not UDP -> drop
    (0x28, 0, 0, 0x00000014),  # (4) ldh  [20]            ; A = frag off (14+6)
    (0x45, 4, 0, 0x00001fff),  # (5) jset #0x1fff jt ->10 ; fragmented -> drop
    (0xb1, 0, 0, 0x0000000e),  # (6) ldxb 4*([14]&0xf)    ; X = IP hdr length
    (0x48, 0, 0, 0x00000010),  # (7) ldh  [x + 16]        ; A = dport (14+X+2)
    (0x15, 0, 1, 0x00000043),  # (8) jeq  #67     jf ->10 ; not dst 67 -> drop
    (0x06, 0, 0, 0x0000ffff),  # (9) ret  #65535          ; accept (snaplen)
    (0x06, 0, 0, 0x00000000),  # (10) ret #0              ; drop
]


def _attach_dhcp_bpf(sock):
    """Attach an in-kernel BPF filter so only UDP dst-port-67 frames wake
    userspace.

    Best-effort: if the kernel refuses the filter the daemon keeps working
    through the existing userspace checks, it just loses the early drop.
    """
    try:
        prog = b"".join(struct.pack("HBBI", *ins) for ins in _BPF_DHCP)
        buf = ctypes.create_string_buffer(prog)
        # struct sock_fprog { unsigned short len; struct sock_filter *filter;
        # }; native alignment pads the pointer to an 8-byte boundary on 64-bit.
        fprog = struct.pack("HL", len(_BPF_DHCP),
                            ctypes.cast(buf, ctypes.c_void_p).value)
        sock.setsockopt(socket.SOL_SOCKET, SO_ATTACH_FILTER, fprog)
        log.info("Attached BPF filter to raw socket (dst port 67)")
    except OSError:
        log.warning("BPF attach failed, userspace filter -fallback")


MSG_DISCOVER = 1
MSG_OFFER = 2
MSG_REQUEST = 3
MSG_DECLINE = 4
MSG_ACK = 5
MSG_NAK = 6
MSG_RELEASE = 7
MSG_INFORM = 8

OPT_SUBNET_MASK = 1
OPT_ROUTERS = 3
OPT_DNS = 6
OPT_DOMAIN_NAME = 15
OPT_HOSTNAME = 12
OPT_BROADCAST = 28
OPT_REQUESTED_IP = 50
OPT_LEASE_TIME = 51
OPT_MSG_TYPE = 53
OPT_SERVER_ID = 54
OPT_MESSAGE = 56
OPT_CLIENT_ID = 61
OPT_WPAD = 252
OPT_END = 255
OPT_PAD = 0
# RFC 951/2131: minimum BOOTP payload some relays/clients expect; anything
# shorter may be silently dropped by strict implementations.
DHCP_MIN_PACKET_SIZE = 300


def _pad_to_min_bootp(packet):
    if len(packet) < DHCP_MIN_PACKET_SIZE:
        packet = packet + bytes(DHCP_MIN_PACKET_SIZE - len(packet))
    return packet


CONCAT_OPTS = {3, 6, OPT_CLIENT_ID}

# =============================================================================
# CONFIG ERROR
# =============================================================================


class ConfigError(Exception):
    pass


def log_config_error(err, level, flag):
    """Logs a ConfigError, split in [1/2]/[2/2] when it has two lines."""
    error_lines = str(err).splitlines()
    for index, error_line in enumerate(error_lines):
        marker = f"[{index + 1}/2] " if len(error_lines) == 2 else ""
        level("%s%s%s", marker, error_line,
              f" {flag}" if index == len(error_lines) - 1 else "")


_UH_MAC = re.compile(r'^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$')

# =============================================================================
# DEFAULTS PARSER
# =============================================================================


# pydhcp.env is the single source of truth for two distinct groups of keys,
# both read directly here (the file is never sourced/eval'd, so a tampered
# pydhcp.env cannot execute code):
#   1. Bootstrap values -- the equivalent of the old /etc/default/isc-dhcp-server
#      (config and leases paths, interface, user/group). Shared with
#      pyleases.sh/pywebmin.sh.
#   2. pydhcp's own extra features, with no isc-dhcp-server/dhcpd.conf
#      equivalent (ping cache TTL, allocation rate-limit, DISCOVER
#      reservation TTL) -- unlike lease timers/ping-check/abandon-lease-time/
#      WPAD, which DO have a dhcpd.conf equivalent and so live in
#      pydhcpd.conf instead, same as isc-dhcp-server (see DHCPConfig).
def parse_defaults(path):
    defaults = {
        "conf":        CONF_FILE,
        "pid":         PID_FILE,
        "leases":      LEASES_FILE,
        "interface":   "",
        "user":        "pydhcpd",
        "group":       "pydhcpd",
        "ping_cache_ttl":    _PING_CACHE_TTL,
        "rate_limit_window": LeaseManager._RATE_LIMIT_WINDOW,
        "rate_limit_max":    LeaseManager._RATE_LIMIT_MAX,
        "reservation_ttl":   LeaseManager._RESERVATION_TTL,
    }
    if not os.path.isfile(path):
        log.warning("pydhcp.env missing -fallback")
        return defaults
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line.startswith("#") or "=" not in line:
                continue
            key, _, val = line.partition("=")
            val = val.strip()
            if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or
                                  (val[0] == "'" and val[-1] == "'")):
                val = val[1:-1]
            val = val.strip()
            key = key.strip()
            if key == "DHCPDv4_CONF":
                defaults["conf"] = val
            elif key == "PYDHCPD_LEASES":
                defaults["leases"] = val
            elif key == "INTERFACESv4":
                defaults["interface"] = val.split()[0] if val.split() else ""
            elif key == "DAEMON_USER":
                defaults["user"] = val
            elif key == "DAEMON_GROUP":
                defaults["group"] = val
            elif key in ("PING_CACHE_TTL_SECONDS", "RATE_LIMIT_WINDOW_SECONDS",
                         "RATE_LIMIT_MAX", "RESERVATION_TTL_SECONDS"):
                dest = {
                    "PING_CACHE_TTL_SECONDS":    "ping_cache_ttl",
                    "RATE_LIMIT_WINDOW_SECONDS": "rate_limit_window",
                    "RATE_LIMIT_MAX":            "rate_limit_max",
                    "RESERVATION_TTL_SECONDS":   "reservation_ttl",
                }[key]
                try:
                    parsed = int(val)
                except ValueError:
                    log.warning("%.26s invalid -fallback", key)
                else:
                    if parsed < 1:
                        log.warning("%.26s low -fallback", key)
                    else:
                        defaults[dest] = parsed
    return defaults

# =============================================================================
# CONF PARSER
# =============================================================================


# Directives read from pydhcpd.conf; only lowercase is accepted
_KEYWORDS = re.compile(
    r'(?<![\w.:-])(?:abandon-lease-time|allow|authoritative|broadcast-address|'
    r'class|cleanup-interval|code|declines|default-lease-time|deny|'
    r'dhcp-client-identifier|domain-name|domain-name-servers|duplicates|'
    r'ethernet|false|fixed-address|hardware|host|'
    r'known-clients|match|max-lease-time|members|min-lease-time|netmask|not|'
    r'of|one-lease-per-client|option|pick-first-value|ping-check|ping-timeout|'
    r'pool|range|routers|server-identifier|subclass|subnet|text|true|'
    r'unknown-clients|wpad)(?![\w.:-])', re.IGNORECASE)


class DHCPConfig:
    def __init__(self):
        self.server_id = ""
        self.authoritative = True
        self.deny_duplicates = False
        self.deny_declines = False
        self.ping_check = False
        self.ping_timeout = 1

        self.subnet = ""
        self.netmask = ""
        self.routers = ""
        self.broadcast = ""
        self.dns_servers = []
        self.domain_name = ""
        self.wpad_url = ""
        self.min_lease = 300
        self.default_lease = 7200
        self.max_lease = 86400

        self.pool_range_start = ""
        self.pool_range_end = ""
        self.pool_min_lease = 60
        self.pool_def_lease = 60
        self.pool_max_lease = 60

        self.cleanup_interval = 60
        self.abandon_lease_time = 60

        self.pools = []
        self.classes = {}

        self.static_hosts = {}
        self.blocked_macs = set()

    def load(self, path):
        if not os.path.isfile(path):
            raise ConfigError(f"{os.path.basename(path)} file not found")

        try:
            with open(path) as f:
                raw = f.read()
        except UnicodeDecodeError as err:
            raise ConfigError("cannot decode pydhcpd.conf") from err

        raw = re.sub(
            r'"(?:[^"\\]|\\.)*"|#[^\n]*',
            lambda m: m.group(0) if m.group(0).startswith('"') else '',
            raw,
        )

        self._parse(raw)
        self._validate()
        log.info("Config loaded: %d hosts, %d blocked",
                 len(self.static_hosts), len(self.blocked_macs))

    def _validate(self):
        if not self.subnet or not self.netmask:
            raise ConfigError("subnet/netmask not configured")
        try:
            network = ipaddress.IPv4Network(
                f"{self.subnet}/{self.netmask}", strict=False)
            if str(network.netmask) != self.netmask:
                raise ValueError("expected a contiguous netmask")
        except ValueError as err:
            raise ConfigError(
                "invalid subnet/netmask "
                f"{self.subnet}/{self.netmask}") from err

        for label, value in (
                ("server-identifier", self.server_id),
                ("subnet netmask", self.netmask),
                ("option routers", self.routers),
                ("option broadcast-address", self.broadcast)):
            if value:
                try:
                    ipaddress.IPv4Address(value)
                except ValueError as err:
                    raise ConfigError(
                        f"{label} {value}\ninvalid IPv4 address") from err

        for h_mac, h_ip in self.static_hosts.items():
            try:
                h_addr = ipaddress.IPv4Address(h_ip)
            except ValueError as err:
                raise ConfigError(
                    f"host {h_mac}\ninvalid IP {h_ip}") from err
            if self.subnet and self.netmask:
                try:
                    net = ipaddress.IPv4Network(
                        f"{self.subnet}/{self.netmask}", strict=False)
                except ValueError:
                    net = None
                if net is not None and h_addr not in net:
                    raise ConfigError(
                        f"host {h_mac}\nIP {h_ip} outside {net}")
                if net is not None and h_addr in (net.network_address,
                                                  net.broadcast_address):
                    raise ConfigError(
                        f"host {h_mac} IP {h_ip}\nnetwork/broadcast in {net}")
            if self.server_id and h_ip == self.server_id:
                raise ConfigError(
                    f"host {h_mac}\nIP {h_ip} is server-identifier")

        all_ranges = [r for entry in self.pools for r in entry["ranges"]]
        if not all_ranges and self.pool_range_start and self.pool_range_end:
            all_ranges = [(self.pool_range_start, self.pool_range_end)]
        for _r_start, _r_end in all_ranges:
            try:
                s = ipaddress.IPv4Address(_r_start)
                e = ipaddress.IPv4Address(_r_end)
                if s > e:
                    raise ConfigError(f"pool {s}-{e}\nrange start exceeds end")
                if self.subnet and self.netmask:
                    net = ipaddress.IPv4Network(
                        f"{self.subnet}/{self.netmask}", strict=False)
                    if s not in net or e not in net:
                        raise ConfigError(
                            f"pool {s}-{e}\nrange outside subnet {net}")
                for h_mac, h_ip in self.static_hosts.items():
                    if s <= ipaddress.IPv4Address(h_ip) <= e:
                        raise ConfigError(
                            f"host {h_mac} IP {h_ip}\nin pool {s}-{e}")

                if self.server_id:
                    try:
                        if s <= ipaddress.IPv4Address(self.server_id) <= e:
                            raise ConfigError(
                                f"server-identifier {self.server_id}\n"
                                f"overlaps pool {s}-{e}")
                    except ValueError:
                        pass

                if self.routers:
                    try:
                        if s <= ipaddress.IPv4Address(self.routers) <= e:
                            raise ConfigError(
                                f"router {self.routers}\n"
                                f"overlaps pool {s}-{e}")
                    except ValueError:
                        pass

                pool_size = int(e) - int(s) + 1
                if pool_size > 65536:  # PyDHCP cap, see README, Fixed values
                    raise ConfigError(
                        f"pool {s}-{e}: {pool_size} IPs, max 65536")
            except ValueError as err:
                raise ConfigError(
                    f"pool: invalid range {_r_start}-{_r_end}") from err

        seen_ips = {}
        for mac, ip in self.static_hosts.items():
            if ip in seen_ips:
                raise ConfigError(
                    f"IP {ip}\nassigned to {seen_ips[ip]} and {mac}")
            seen_ips[ip] = mac

        if self.domain_name:
            labels = self.domain_name.split(".")
            if (len(self.domain_name) > 253 or len(labels) < 2
                    or not all(re.fullmatch(
                        r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?",
                        label) for label in labels)
                    or not re.fullmatch(r"[A-Za-z]{2,}", labels[-1])):
                raise ConfigError("option domain-name: invalid domain")

        # DHCP option format, see README, Fixed values
        if self.wpad_url and len(self.wpad_url.encode()) > 255:
            raise ConfigError(
                f"WPAD URL: {len(self.wpad_url.encode())} bytes, max 255")
        if len(self.dns_servers) > 63:
            raise ConfigError(
                f"DNS servers: {len(self.dns_servers)} configured, max 63")

        for label, lo, mid, hi in (
                ("lease-time", self.min_lease, self.default_lease,
                 self.max_lease),
                ("pool lease-time", self.pool_min_lease,
                 self.pool_def_lease, self.pool_max_lease)):
            if not (0 < lo <= mid <= hi < 2**32):
                raise ConfigError(
                    f"{label} {lo}/{mid}/{hi}\n"
                    "require 0<min<=default<=max<2^32")

        for _p in self.pools:
            if not (0 < _p["min"] <= _p["def"] <= _p["max"] < 2**32):
                raise ConfigError(
                    f"pool lease {_p['min']}/{_p['def']}/{_p['max']}\n"
                    "require 0<min<=default<=max<2^32")

        if self.cleanup_interval > self.pool_min_lease:
            log.warning("cleanup-interval %d > pool min %d -alert",
                        self.cleanup_interval, self.pool_min_lease)

    @staticmethod
    def _balanced_braces(text, start):
        depth = 1
        i = start
        in_string = False
        escape_next = False
        string_char = None
        while i < len(text):
            c = text[i]

            if not escape_next and (c == '"' or c == "'"):
                if not in_string:
                    in_string = True
                    string_char = c
                elif c == string_char:
                    in_string = False

            if not in_string:
                if c == '{':
                    depth += 1
                elif c == '}':
                    depth -= 1
                    if depth == 0:
                        return text[start:i]

            escape_next = (c == '\\' and not escape_next)
            i += 1
        return None

    def _parse(self, raw):
        # Quoted text and host names are values, not directives
        words = re.sub(r'"(?:[^"\\]|\\.)*"|(?<=\bhost)\s+[^\s{]+', ' ', raw,
                       flags=re.IGNORECASE)
        for m in _KEYWORDS.finditer(words):
            if m.group(0) != m.group(0).lower():
                raise ConfigError(f"{m.group(0)} must be lowercase")

        m = re.search(r'\bcleanup-interval\s+(\d+)\s*;', raw)
        if m:
            requested = int(m.group(1))
            self.cleanup_interval = max(5, requested)
            if requested < 5:
                log.warning("cleanup-interval %d < 5 -fallback", requested)

        m = re.search(r'\babandon-lease-time\s+(\d+)\s*;', raw)
        if m:
            self.abandon_lease_time = int(m.group(1))

        # pydhcpd is authoritative by default: an explicit "not authoritative;"
        # is the only way to disable it, and "authoritative;" is accepted as a
        # no-op for dhcpd.conf compatibility. This diverges from
        # isc-dhcp-server, where omitting the directive means non-authoritative
        # -- see README.
        if re.search(r'\bnot\s+authoritative\s*;', raw):
            self.authoritative = False
        else:
            self.authoritative = True
        self.deny_duplicates = bool(re.search(r'\bdeny\s+duplicates\s*;', raw))
        self.deny_declines = bool(re.search(r'\bdeny\s+declines\s*;', raw))
        self.ping_check = bool(re.search(r'\bping-check\s+true\s*;', raw))

        m = re.search(r'\bping-timeout\s+(\d+)\s*;', raw)
        if m:
            self.ping_timeout = int(m.group(1))

        m = re.search(r'\bserver-identifier\s+([\d.]+)\s*;', raw)
        if m:
            self.server_id = m.group(1)

        for m in re.finditer(
            r'\bhost\s+(\S+)\s*\{(.*?)\}',
            raw, re.IGNORECASE | re.DOTALL
        ):
            host_name = m.group(1)
            block = m.group(2)
            mac_m = re.search(r'hardware\s+ethernet\s+([^\s;]+)\s*;', block,
                              re.IGNORECASE)
            ip_m = re.search(r'fixed-address\s+([\d.]+)\s*;', block,
                             re.IGNORECASE)
            if not mac_m or not ip_m:
                log.info("Incomplete host %.20s -skip", host_name)
                continue
            mac = mac_m.group(1).lower()
            if not _UH_MAC.match(mac):
                log.info("Invalid MAC %.17s -skip", mac_m.group(1))
                continue
            if mac in self.static_hosts:
                raise ConfigError(
                    f"MAC {mac}\nduplicate host {host_name}, "
                    f"existing IP {self.static_hosts[mac]}")
            self.static_hosts[mac] = ip_m.group(1)

        for m in re.finditer(
            r'\bsubclass\s+"([^"]+)"\s+1:([^\s;]+)\s*;',
            raw, re.IGNORECASE
        ):
            cls = m.group(1)
            mac = m.group(2).lower()
            if not _UH_MAC.match(mac):
                log.info("Invalid MAC %.17s -skip", m.group(2))
                continue
            self.classes.setdefault(cls.lower(), set()).add(mac)
        self.blocked_macs = self.classes.get("blockdhcp", set())

        m = re.search(r'\bsubnet\s+([\d.]+)\s+netmask\s+([\d.]+)\s*\{', raw)
        if m:
            subnet_body = self._balanced_braces(raw, m.end())
            if subnet_body is None:
                raise ConfigError(
                    f"subnet {m.group(1)}/{m.group(2)}\nmissing closing brace")
            self.subnet = m.group(1)
            self.netmask = m.group(2)
            self._parse_subnet(subnet_body)

    def _parse_subnet(self, body):
        m = re.search(r'option\s+routers\s+([^;]+);', body)
        if m:
            entries = [s.strip() for s in m.group(1).split(",") if s.strip()]
            if entries:
                first = entries[0]
                if re.match(r'^\d+\.\d+\.\d+\.\d+$', first):
                    self.routers = first
                    if len(entries) > 1:
                        log.info("option routers: %d extra ignored -skip",
                                 len(entries) - 1)
                else:
                    log.info("Invalid router IP: %.17s -skip", first)

        m = re.search(r'option\s+broadcast-address\s+([\d.]+)\s*;', body)
        if m:
            self.broadcast = m.group(1)

        m = re.search(r'option\s+domain-name-servers\s+([^;]+);', body)
        if m:
            entries = [s.strip() for s in m.group(1).split(",") if s.strip()]
            resolved = []
            for entry in entries:
                if re.match(r'^\d+\.\d+\.\d+\.\d+$', entry):
                    try:
                        ipaddress.IPv4Address(entry)
                        resolved.append(entry)
                    except ValueError:
                        log.info("DNS entry invalid: %.20s -skip", entry)
                else:
                    # Hostnames are not accepted: resolving them blocks the
                    # main thread (including SIGHUP reload) for an unbounded
                    # time.
                    log.info("DNS entry invalid: %.20s -skip", entry)
            self.dns_servers = resolved

        if re.search(r'\boption\s+domain-name\s', body):
            domain = re.search(r'\boption\s+domain-name\s+"([^"\n]*)"\s*;',
                               body)
            if not domain:
                raise ConfigError(
                    "option domain-name: expected a quoted domain")
            self.domain_name = domain.group(1).lower()
            if not self.domain_name:
                raise ConfigError("option domain-name: empty domain")

        m = re.search(r'option\s+wpad\s+"([^"]+)"\s*;', body)
        if m:
            self.wpad_url = m.group(1)

        raw_pools = []
        subnet_only = ""
        cursor = 0
        while True:
            pool_m = re.compile(r'\bpool\s*\{').search(body, cursor)
            if not pool_m:
                subnet_only += body[cursor:]
                break
            text = self._balanced_braces(body, pool_m.end())
            if text is None:
                subnet_only += body[cursor:]
                break
            subnet_only += body[cursor:pool_m.start()]
            raw_pools.append(text)
            cursor = pool_m.end() + len(text) + 1

        if re.search(r'\brange\s', subnet_only):
            log.warning("range outside pool ignored -alert")

        m = re.search(r'min-lease-time\s+(\d+)\s*;', subnet_only)
        if m:
            self.min_lease = int(m.group(1))

        m = re.search(r'default-lease-time\s+(\d+)\s*;', subnet_only)
        if m:
            self.default_lease = int(m.group(1))

        m = re.search(r'max-lease-time\s+(\d+)\s*;', subnet_only)
        if m:
            self.max_lease = int(m.group(1))

        for text in raw_pools:
            entry = {
                "ranges": re.findall(r'range\s+([\d.]+)\s+([\d.]+)\s*;', text),
                "deny": {c.lower() for c in
                         re.findall(
                             r'\bdeny\s+members\s+of\s+"([^"]+)"\s*;', text)},
                "allow": {c.lower() for c in
                          re.findall(
                              r'\ballow\s+members\s+of\s+"([^"]+)"\s*;',
                              text)},
                "deny_unknown": bool(
                    re.search(r'\bdeny\s+unknown-clients\s*;', text)),
                "allow_unknown": bool(
                    re.search(r'\ballow\s+unknown-clients\s*;', text)),
                "deny_known": bool(
                    re.search(r'\bdeny\s+known-clients\s*;', text)),
                "allow_known": bool(
                    re.search(r'\ballow\s+known-clients\s*;', text)),
                "min": 60, "def": 60, "max": 60,
            }
            for key, name in (("min", "min-lease-time"),
                              ("def", "default-lease-time"),
                              ("max", "max-lease-time")):
                m = re.search(name + r'\s+(\d+)\s*;', text)
                if m:
                    entry[key] = int(m.group(1))
            self.pools.append(entry)

        if self.pools:
            first = self.pools[0]
            if first["ranges"]:
                self.pool_range_start, self.pool_range_end = first["ranges"][0]
            self.pool_min_lease = first["min"]
            self.pool_def_lease = first["def"]
            self.pool_max_lease = first["max"]

# =============================================================================
# LEASE MANAGER
# =============================================================================


LEASE_DATE_FMT = "%Y/%m/%d %H:%M:%S"


class Lease:
    def __init__(self, ip, mac, hostname, start, end, binding="active"):
        self.ip = ip
        self.mac = mac
        self.hostname = re.sub(r'[\x00-\x1f\x7f"\\;{}%]', '',
                               str(hostname))[:64]
        self.start = start
        self.end = end
        self.binding = binding

    def is_expired(self):
        return time.time() > self.end

    def to_conf(self):
        fmt = "%w " + LEASE_DATE_FMT
        start_str = datetime.fromtimestamp(self.start,
                                           tz=timezone.utc).strftime(fmt)
        end_str = datetime.fromtimestamp(self.end,
                                         tz=timezone.utc).strftime(fmt)
        lines = [
            f"lease {self.ip} {{",
            f"  starts {start_str};",
            f"  ends {end_str};",
            f"  binding state {self.binding};",
            f"  hardware ethernet {self.mac};",
        ]
        if self.hostname:
            lines.append(f"  client-hostname \"{self.hostname}\";")
        lines.append("}")
        return "\n".join(lines) + "\n"


class LeaseManager:
    # Token-bucket rate-limit for DISCOVER/REQUEST: at most this many new lease
    # allocations per MAC within the sliding window, to limit pool exhaustion
    # by an attacker rotating MACs. No isc-dhcp-server equivalent -- pydhcp's
    # own feature, overridable via RATE_LIMIT_WINDOW_SECONDS/RATE_LIMIT_MAX in
    # pydhcp.env (read directly, not through pydhcpd.conf; see __init__).
    _RATE_LIMIT_WINDOW = 60   # seconds
    _RATE_LIMIT_MAX = 5    # allocations per window per MAC

    # A DISCOVER only ever earns a short-lived, in-memory-only reservation —
    # never a full-duration lease. It's promoted to a real lease only when
    # the matching REQUEST arrives. This keeps a DISCOVER flood (trivially
    # forged, one MAC per packet) from being able to hold pool IPs hostage
    # for hours; the reservation self-expires in seconds regardless of
    # whether the client ever follows up. No isc-dhcp-server equivalent --
    # pydhcp's own feature, overridable via RESERVATION_TTL_SECONDS in
    # pydhcp.env (read directly, not through pydhcpd.conf; see __init__).
    _RESERVATION_TTL = 30     # seconds

    def __init__(self, path, config, daemon_user="pydhcpd",
                 daemon_group="pydhcpd",
                 quarantine_duration=60, rate_limit_window=None,
                 rate_limit_max=None,
                 reservation_ttl=None):
        self.path = path
        self.config = config
        self.quarantine_duration = quarantine_duration
        if rate_limit_window is not None:
            self._RATE_LIMIT_WINDOW = rate_limit_window
        if rate_limit_max is not None:
            self._RATE_LIMIT_MAX = rate_limit_max
        if reservation_ttl is not None:
            self._RESERVATION_TTL = reservation_ttl
        self.lock = threading.RLock()
        self._write_lock = threading.Lock()
        self.leases = {}
        # ip -> (mac, expiry_ts); provisional, never persisted
        self._reservations = {}
        self._alloc_counter = 0
        self._quarantine = {}
        self._rate = {}   # mac -> deque of timestamps
        self._uid = None
        self._gid = None
        self._daemon_user = daemon_user
        self._daemon_group = daemon_group
        try:
            self._uid = pwd.getpwnam(daemon_user).pw_uid
            self._gid = grp.getgrnam(daemon_group).gr_gid
        except KeyError:
            log.info("%s:%s missing, chown -skip", daemon_user, daemon_group)
        self._load()
        self._build_pool()
        self._prune_stale_leases()

    def _prune_stale_leases(self):
        # A lease loaded from disk whose IP is no longer in the pool (e.g.
        # the admin edited pydhcpd.conf's range and restarted instead of
        # reloading) must not survive in memory -- apply_config() already
        # prunes this on SIGHUP reload; do the same here so a restart leaves
        # the same guarantee.
        with self.lock:
            stale = [ip for ip in list(self.leases)
                     if ip not in self.pool
                     and ip not in self.config.static_hosts.values()]
            for ip in stale:
                log.info("Removing lease %.15s (outside pool)", ip)
                del self.leases[ip]
            snapshot = (dict(self.leases)
                        if (stale or self._dropped_on_load
                            or self._expired_on_load) else None)
        if self._dropped_on_load:
            log.info("Removed %d unreadable lease(s)", self._dropped_on_load)
        if self._expired_on_load:
            log.info("Removed %d expired lease(s)", self._expired_on_load)
        if snapshot is not None:
            self._save_snapshot(snapshot)

    def _load(self):
        self._dropped_on_load = 0
        self._expired_on_load = 0
        if not os.path.isfile(self.path):
            return
        with open(self.path) as f:
            raw = f.read()
        for m in re.finditer(
            r'lease\s+([\d.]+)\s*\{(.*?)\}',
            raw, re.DOTALL
        ):
            ip = m.group(1)
            body = m.group(2)

            try:
                ipaddress.IPv4Address(ip)
            except ValueError:
                log.info("Invalid lease IP: %.15s -skip", ip)
                self._dropped_on_load += 1
                continue

            mac_m = re.search(r'hardware\s+ethernet\s+([\da-f:]+)\s*;', body,
                              re.IGNORECASE)
            host_m = re.search(r'client-hostname\s+"([^"]+)"\s*;', body)
            bind_m = re.search(r'binding\s+state\s+(\w+)\s*;', body)
            start_m = re.search(r'starts\s+\d+\s+([\d/]+ [\d:]+)\s*;', body)
            end_m = re.search(r'ends\s+\d+\s+([\d/]+ [\d:]+)\s*;', body)

            if not mac_m:
                log.info("Lease %.15s: no MAC line -skip", ip)
                self._dropped_on_load += 1
                continue
            if not end_m:
                log.info("Lease %.15s: no ends line -skip", ip)
                self._dropped_on_load += 1
                continue

            mac = mac_m.group(1).lower()
            if not _UH_MAC.match(mac):
                log.info("Lease %.15s: invalid MAC -skip", ip)
                self._dropped_on_load += 1
                continue
            hostname = host_m.group(1) if host_m else ""
            binding = bind_m.group(1) if bind_m else "active"
            try:
                end = datetime.strptime(end_m.group(1),
                                        LEASE_DATE_FMT).replace(
                    tzinfo=timezone.utc).timestamp()
            except ValueError:
                log.info("Lease %.15s: bad ends date -skip", ip)
                self._dropped_on_load += 1
                continue

            if start_m:
                try:
                    start = datetime.strptime(start_m.group(1),
                                              LEASE_DATE_FMT).replace(
                        tzinfo=timezone.utc).timestamp()
                except ValueError:
                    start = time.time()
            else:
                start = time.time()

            lease = Lease(ip, mac, hostname, start, end, binding)
            if not lease.is_expired():
                self.leases[ip] = lease
            else:
                self._expired_on_load += 1

        log.info("Leases loaded: %d entries", len(self.leases))

    @staticmethod
    def _pool_addresses(config, ranges, pool_num):
        addrs = set()
        network_addr = None
        broadcast_addr = None
        if config.subnet and config.netmask:
            try:
                net = ipaddress.IPv4Network(
                    f"{config.subnet}/{config.netmask}", strict=False)
                network_addr = str(net.network_address)
                broadcast_addr = str(net.broadcast_address)
            except ValueError:
                pass
        for r_start, r_end in ranges:
            try:
                ip = ipaddress.IPv4Address(r_start)
                end = ipaddress.IPv4Address(r_end)
            except ValueError:
                log.info("pool %d: %.15s-%.15s -skip",
                         pool_num, r_start, r_end)
                continue
            while ip <= end:
                ip_str = str(ip)
                exclude = False
                if network_addr and broadcast_addr:
                    if ip_str == network_addr or ip_str == broadcast_addr:
                        exclude = True
                elif ip_str.endswith('.0') or ip_str.endswith('.255'):
                    exclude = True
                if not exclude:
                    addrs.add(ip_str)
                ip += 1
        return addrs

    @staticmethod
    def _compute_pools(config):
        return [(entry, LeaseManager._pool_addresses(config, entry["ranges"],
                                                     pool_num))
                for pool_num, entry in enumerate(config.pools, start=1)]

    @staticmethod
    def _compute_pool(config):
        union = set()
        for _entry, addrs in LeaseManager._compute_pools(config):
            union |= addrs
        return union

    def _build_pool(self):
        with self.lock:
            self.pool_list = self._compute_pools(self.config)
            self.pool = set()
            for _entry, addrs in self.pool_list:
                self.pool |= addrs

    def _pool_admits(self, entry, mac):
        classes = self.config.classes
        for cls in entry["deny"]:
            if mac in classes.get(cls, ()):
                return False
        known = mac in self.config.static_hosts
        if entry["deny_unknown"] and not known:
            return False
        if entry["deny_known"] and known:
            return False
        if entry["allow"] or entry["allow_unknown"] or entry["allow_known"]:
            if any(mac in classes.get(cls, ()) for cls in entry["allow"]):
                return True
            if entry["allow_unknown"] and not known:
                return True
            if entry["allow_known"] and known:
                return True
            return False
        return True

    def _eligible_addresses(self, mac):
        return next((addrs for entry, addrs in self.pool_list
                     if self._pool_admits(entry, mac)), ())

    def pool_lease_for(self, mac):
        # Same pool-selection logic as allocate(): the first pool that admits
        # this MAC, not always the first pool declared. Used by the "deny
        # duplicates" re-offer path in _handle_discover(), which never calls
        # allocate() (it re-offers an existing lease instead), so the
        # announced lease-time would otherwise always be the first pool's.
        with self.lock:
            for entry, _addrs in self.pool_list:
                if self._pool_admits(entry, mac):
                    return entry["def"]
            return self.config.pool_def_lease

    @staticmethod
    def _ip_key(ip):
        return tuple(int(o) for o in ip.split('.'))

    def get_by_mac(self, mac):
        mac = mac.lower()
        with self.lock:
            for lease in self.leases.values():
                if lease.mac == mac and not lease.is_expired():
                    return lease
        return None

    def get_static(self, mac):
        mac = mac.lower()
        with self.lock:
            return self.config.static_hosts.get(mac)

    def quarantine_ip(self, ip, duration=None):
        with self.lock:
            if duration is None:
                duration = self.quarantine_duration
            self._quarantine[ip] = time.time() + duration

    def allocate(self, mac, hostname, requested_ip=None, hint_ip=None,
                 persist=True, provisional=False, pending_ip=None):
        mac = mac.lower()
        # Rate-limit per client MAC (chaddr) so that multiple clients behind
        # the same relay do not share a single rate-limit bucket.
        rate_key = mac
        # Captured inside the lock, written to disk after the lock is released
        # so fsync does not block concurrent allocations. Provisional grants
        # (DISCOVER) never touch self.leases or disk at all — see _grant().
        snapshot_to_save = None
        try:
            with self.lock:
                static_ip = self.config.static_hosts.get(mac)
                if static_ip:
                    return static_ip, self.config.default_lease, None

                addrs = None
                pool_lease = self.config.pool_def_lease
                for entry, entry_addrs in self.pool_list:
                    if self._pool_admits(entry, mac):
                        addrs = entry_addrs
                        pool_lease = entry["def"]
                        break
                if addrs is None:
                    if mac in self.config.classes.get("blockdhcp", ()):
                        return None, None, "deny members of blockdhcp"
                    return None, None, "no pool admits this client"

                # Sliding-window rate-limit: reject new allocations from MACs
                # that have already consumed their quota in the last window.
                now = time.time()
                window_start = now - self._RATE_LIMIT_WINDOW
                bucket = self._rate.setdefault(rate_key, collections.deque())
                while bucket and bucket[0] < window_start:
                    bucket.popleft()
                # A REQUEST that renews the exact IP this MAC already holds
                # (active lease, or a live reservation from its own DISCOVER)
                # never consumes a new pool address, so the allocation
                # rate-limit — which exists only to throttle NEW allocations —
                # must not reject it. This mirrors the counter logic below,
                # which already declines to count such requests toward the
                # quota.
                renewing_own_ip = False
                if requested_ip and requested_ip != "0.0.0.0":
                    held = self.leases.get(requested_ip)
                    if held and not held.is_expired() and held.mac == mac:
                        renewing_own_ip = True
                    else:
                        resv = self._reservations.get(requested_ip)
                        if resv and resv[0] == mac and resv[1] > now:
                            renewing_own_ip = True
                if len(bucket) >= self._RATE_LIMIT_MAX and not renewing_own_ip:
                    own_ip = None
                    if provisional:
                        own_ip = self._get_own_ip(mac, now, addrs,
                                                  pending_ip or hint_ip)
                    if not own_ip or self._quarantine.get(own_ip, 0) > now:
                        log.warning("Rate-limit hit: %.17s -alert", rate_key)
                        return None, None, "rate limited"
                    # The client already holds this IP: offer it again.
                    hint_ip = own_ip

                def _held_by_other(ip):
                    lease = self.leases.get(ip)
                    if lease and not lease.is_expired() and lease.mac != mac:
                        return True
                    resv = self._reservations.get(ip)
                    if resv and resv[1] > now and resv[0] != mac:
                        return True
                    if self._quarantine.get(ip, 0) > now:
                        return True
                    return False

                def _grant(ip):
                    nonlocal snapshot_to_save
                    if provisional:
                        self._reserve_locked(ip, mac, now)
                    else:
                        # Enforce one pool lease per MAC: drop any other pool
                        # lease this MAC already holds so granting `ip` never
                        # leaves two leases alive for the same client.
                        for other_ip, other_lease in list(self.leases.items()):
                            if (other_lease.mac == mac and other_ip != ip
                                    and other_ip in self.pool):
                                del self.leases[other_ip]
                        self._reservations.pop(ip, None)
                        snapshot_to_save = self._create_lease_locked(
                            ip, mac, hostname, pool_lease)

                # requested_ip (REQUEST, option 50) is a hard requirement:
                # if it cannot be honored, the caller must NAK. hint_ip
                # (DISCOVER, option 50) is only a preference: if it cannot
                # be honored, fall through to normal pool selection instead
                # of failing the DISCOVER outright.
                is_hard = bool(requested_ip and requested_ip != "0.0.0.0")
                if is_hard:
                    candidate = requested_ip
                elif hint_ip and hint_ip != "0.0.0.0":
                    candidate = hint_ip
                else:
                    candidate = None

                if candidate and candidate in addrs:
                    static_ips = set(self.config.static_hosts.values())
                    reserved_for_other = (
                        candidate in static_ips
                        and self.config.static_hosts.get(mac) != candidate)
                    if reserved_for_other:
                        if is_hard:
                            return None, None, "IP reserved for static host"
                        # soft hint pointing at someone else's static IP:
                        # ignore it and fall through to normal pool selection
                        # below.
                    elif not _held_by_other(candidate):
                        already_held_by_self = (
                            (self.leases.get(candidate)
                             and self.leases[candidate].mac == mac
                             and not self.leases[candidate].is_expired())
                            or (self._reservations.get(
                                candidate, (None, 0))[0] == mac
                                and self._reservations.get(
                                    candidate, (None, 0))[1] > now))
                        if not already_held_by_self:
                            bucket.append(now)
                        _grant(candidate)
                        return candidate, pool_lease, None
                    elif is_hard:
                        existing_lease = self.leases.get(candidate)
                        if existing_lease and not existing_lease.is_expired():
                            return None, None, "requested IP in use"
                        return None, None, "pool exhausted"
                    # else: soft hint already spoken for, fall through.

                if is_hard and candidate not in addrs:
                    return None, None, "requested IP outside of pool"

                ip = self._get_pool_ip(mac, now, addrs)
                if ip:
                    already_held_by_self = (
                        (self.leases.get(ip) and self.leases[ip].mac == mac
                         and not self.leases[ip].is_expired())
                        or (self._reservations.get(ip, (None, 0))[0] == mac
                            and self._reservations.get(
                                ip, (None, 0))[1] > now))
                    if not already_held_by_self:
                        bucket.append(now)
                    _grant(ip)
                    return ip, pool_lease, None

            return None, None, "pool exhausted"
        finally:
            if persist and snapshot_to_save is not None:
                self._save_snapshot(snapshot_to_save)

    def _get_own_ip(self, mac, now, addrs, preferred=None):
        """IP this MAC already holds; a preferred reservation goes first."""
        if preferred in addrs:
            owner, expiry = self._reservations.get(preferred, (None, 0))
            if owner == mac and expiry > now:
                return preferred

        existing = self.get_by_mac(mac)
        if existing and existing.ip in addrs:
            return existing.ip

        for ip, (resv_mac, expiry) in self._reservations.items():
            if resv_mac == mac and expiry > now and ip in addrs:
                return ip

        return None

    def _get_pool_ip(self, mac, now=None, addrs=None):
        if now is None:
            now = time.time()
        if addrs is None:
            addrs = self.pool

        own_ip = self._get_own_ip(mac, now, addrs)
        if own_ip:
            return own_ip

        static_ips = set(self.config.static_hosts.values())
        active_ips = {ip for ip,
                      lease in self.leases.items() if not lease.is_expired()}
        quarantined = {ip for ip, exp in self._quarantine.items() if exp > now}
        reserved = {ip for ip, (_, exp) in self._reservations.items()
                    if exp > now}
        free = addrs - active_ips - static_ips - quarantined - reserved
        if not free:
            return None
        sorted_free = sorted(free, key=self._ip_key)
        idx = self._alloc_counter % len(sorted_free)
        # internal state, see README, Fixed values
        self._alloc_counter = (self._alloc_counter + 1) % (2**16)
        return sorted_free[idx]

    def _reserve_locked(self, ip, mac, now):
        # Short-lived, in-memory-only hold until REQUEST or expiry.
        self._reservations[ip] = (mac, now + self._RESERVATION_TTL)

    def _create_lease_locked(self, ip, mac, hostname, duration):
        # Caller must hold self.lock. Mutates self.leases and returns a
        # snapshot the caller is expected to persist after releasing the lock,
        # so disk I/O does not serialize concurrent allocations.
        now = time.time()
        lease = Lease(ip, mac, hostname, now, now + duration)
        self.leases[ip] = lease
        return dict(self.leases)

    def _save_snapshot(self, snapshot):
        if snapshot is None:
            return
        # Multiple worker threads can reach this point concurrently (allocate/
        # release/cleanup_expired/apply_config all persist outside self.lock
        # so disk I/O doesn't serialize allocations). _write_lock ensures only
        # one thread writes at a time, and re-reading self.leases fresh here
        # (instead of trusting the possibly-stale snapshot the caller captured
        # earlier) guarantees whichever write actually lands is never a
        # revert to older data.
        with self._write_lock:
            with self.lock:
                current = dict(self.leases)
            directory = os.path.dirname(self.path) or "."
            fd, tmp_path = tempfile.mkstemp(
                prefix=os.path.basename(self.path) + ".", dir=directory)
            try:
                with os.fdopen(fd, "w") as f:
                    for lease in current.values():
                        f.write(lease.to_conf())
                        f.write("\n")
                    f.flush()
                    os.fsync(f.fileno())
                if self._uid is not None and self._gid is not None:
                    try:
                        os.chown(tmp_path, self._uid, self._gid)
                    except OSError:
                        log.info("Chown %s:%s failed -skip",
                                 self._daemon_user, self._daemon_group)
                os.chmod(tmp_path, 0o640)
                os.replace(tmp_path, self.path)
            except Exception:
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass
                raise

    def release_owned(self, mac, ip, *, decline=False):
        # Release a single lease only when it is currently held by this MAC,
        # with its provisional hold. A DECLINE also quarantines the IP.
        # Returns True if a lease was removed, False otherwise.
        mac = mac.lower()
        with self.lock:
            lease = self.leases.get(ip)
            if not lease or lease.mac != mac or lease.is_expired():
                return False
            del self.leases[ip]
            self.release_reservation_owned(mac, ip)
            if decline:
                self.quarantine_ip(ip)
            snapshot = dict(self.leases)
        self._save_snapshot(snapshot)
        return True

    def release_reservation_owned(self, mac, ip):
        # Drop a provisional (DISCOVER-only) hold immediately, e.g. when a
        # ping-check finds the IP already in use. Never touches disk —
        # reservations are in-memory only.
        mac = mac.lower()
        with self.lock:
            resv = self._reservations.get(ip)
            if resv and resv[0] == mac:
                del self._reservations[ip]
                return True
        return False

    def cleanup_expired(self):
        with self.lock:
            expired = [ip for ip, l in self.leases.items() if l.is_expired()]
            for ip in expired:
                log.info("Lease expired: %.15s", ip)
                del self.leases[ip]
            if expired:
                snapshot = dict(self.leases)
            else:
                snapshot = None
            now = time.time()
            stale = [ip for ip, exp in self._quarantine.items() if exp <= now]
            for ip in stale:
                del self._quarantine[ip]
            stale_reservations = [
                ip for ip, (_, exp) in self._reservations.items()
                if exp <= now]
            for ip in stale_reservations:
                del self._reservations[ip]
            # Drop rate-limit buckets that have aged out completely so the map
            # does not grow unbounded for MACs that never come back (random-MAC
            # privacy on phones rotates the source MAC on every association).
            window_start = now - self._RATE_LIMIT_WINDOW
            stale_rate = []
            for key, bucket in self._rate.items():
                while bucket and bucket[0] < window_start:
                    bucket.popleft()
                if not bucket:
                    stale_rate.append(key)
            for key in stale_rate:
                del self._rate[key]
        if snapshot is not None:
            self._save_snapshot(snapshot)

# =============================================================================
# DHCP PACKET
# =============================================================================


def mac_bytes_to_str(b):
    return ":".join(f"{x:02x}" for x in b[:6])


def mac_str_to_bytes(mac_str):
    if not _UH_MAC.match(mac_str):
        return None
    return bytes(int(x, 16) for x in mac_str.split(":"))


def ip_to_bytes(ip_str):
    return socket.inet_aton(ip_str)


def bytes_to_ip(b):
    return socket.inet_ntoa(b)


def parse_packet(data):
    if len(data) < 240:
        return None

    pkt = {}
    pkt["op"] = data[0]
    if pkt["op"] != 1:
        return None
    pkt["htype"] = data[1]
    if pkt["htype"] != 1:
        return None
    pkt["hlen"] = data[2]
    if pkt["hlen"] != 6:
        return None

    pkt["hops"] = data[3]
    if pkt["hops"] >= 16:
        return None

    pkt["xid"] = data[4:8]
    pkt["flags"] = struct.unpack("!H", data[10:12])[0]
    pkt["ciaddr"] = bytes_to_ip(data[12:16])
    pkt["yiaddr"] = bytes_to_ip(data[16:20])
    pkt["siaddr"] = bytes_to_ip(data[20:24])
    pkt["giaddr"] = bytes_to_ip(data[24:28])
    pkt["chaddr"] = mac_bytes_to_str(data[28:34])

    if data[236:240] != DHCP_MAGIC:
        return None

    pkt["options"] = {}
    i = 240
    data_len = len(data)
    while i < data_len:
        opt = data[i]
        if opt == OPT_END:
            break
        if opt == OPT_PAD:
            i += 1
            continue
        if i + 1 >= data_len:
            break
        length = data[i + 1]

        if i + 2 + length > data_len:
            log.info("Malformed option %d, len %d -skip", opt, length)
            break

        value = data[i + 2: i + 2 + length]

        if opt in CONCAT_OPTS:
            pkt["options"][opt] = pkt["options"].get(opt, b"") + value
        else:
            pkt["options"][opt] = value
        i += 2 + length

    msg_type_opt = pkt["options"].get(OPT_MSG_TYPE, b"\x00")
    if len(msg_type_opt) == 0:
        pkt["msg_type"] = 0
    else:
        pkt["msg_type"] = msg_type_opt[0]
    raw_hostname = pkt["options"].get(OPT_HOSTNAME, b"").decode(
        "ascii", errors="replace").strip("\x00").strip()
    pkt["hostname"] = re.sub(r'[\x00-\x1f\x7f"\\;{}%]', '',
                             raw_hostname).strip()
    opt_req_ip = pkt["options"].get(OPT_REQUESTED_IP, b"\x00\x00\x00\x00")
    pkt["requested_ip"] = (bytes_to_ip(opt_req_ip) if len(opt_req_ip) == 4
                           else "0.0.0.0")

    return pkt


def _append_client_id(options, client_id):
    # RFC 6842: echo the identifier from this message, if present.
    for start in range(0, len(client_id), 255):
        part = client_id[start:start + 255]
        options.extend(bytes([OPT_CLIENT_ID, len(part)]) + part)


def build_packet(msg_type, xid, mac_str, offered_ip, server_ip, config,
                 lease_time,
                 broadcast=True, giaddr="0.0.0.0", client_id=b""):
    if not config.netmask:
        log.warning("netmask not configured -alert")
        return b""

    mac_bytes = mac_str_to_bytes(mac_str)
    if mac_bytes is None:
        log.info("Invalid MAC %.17s -skip", mac_str)
        return b""

    pkt = bytearray(236)
    pkt[0] = 2
    pkt[1] = 1
    pkt[2] = 6
    pkt[3] = 0
    pkt[4:8] = xid
    pkt[10:12] = struct.pack("!H", 0x8000 if broadcast else 0)
    pkt[16:20] = ip_to_bytes(offered_ip)
    pkt[20:24] = ip_to_bytes(server_ip)
    pkt[24:28] = ip_to_bytes(giaddr)
    pkt[28:34] = mac_bytes

    options = bytearray()
    options += DHCP_MAGIC

    def add_opt(code, value):
        nonlocal options
        if len(value) > 255:  # DHCP option format, see README, Fixed values
            log.info("Option %d too long (%d B) -skip", code, len(value))
            return
        options += bytes([code, len(value)]) + value

    add_opt(OPT_MSG_TYPE,  bytes([msg_type]))
    add_opt(OPT_SERVER_ID, ip_to_bytes(server_ip))
    # lease_time is None for an ACK replying to an INFORM: RFC 2131 forbids
    # a lease time there, since INFORM never allocates a lease.
    if lease_time is not None:
        add_opt(OPT_LEASE_TIME, struct.pack("!I", lease_time))
    add_opt(OPT_SUBNET_MASK, ip_to_bytes(config.netmask))

    if config.routers:
        add_opt(OPT_ROUTERS, ip_to_bytes(config.routers))

    if config.broadcast:
        add_opt(OPT_BROADCAST, ip_to_bytes(config.broadcast))

    if config.dns_servers:
        dns_bytes = b"".join(ip_to_bytes(d) for d in config.dns_servers)
        add_opt(OPT_DNS, dns_bytes)

    if config.domain_name:
        add_opt(OPT_DOMAIN_NAME, config.domain_name.encode("ascii"))

    if config.wpad_url:
        add_opt(OPT_WPAD, config.wpad_url.encode())

    _append_client_id(options, client_id)
    options += bytes([OPT_END])

    return _pad_to_min_bootp(bytes(pkt) + bytes(options))


# =============================================================================
# PING CHECK
# =============================================================================

# How long a ping result (alive/dead) is cached before re-checking. No
# isc-dhcp-server equivalent -- pydhcp's own feature, overridable via
# PING_CACHE_TTL_SECONDS in pydhcp.env (read directly, not through
# pydhcpd.conf; see parse_defaults()/main()).

_PING_CACHE_TTL = 120
_ping_cache_lock = threading.Lock()
_ping_cache = {}
_ping_executor = ThreadPoolExecutor(max_workers=4, thread_name_prefix="ping")
# Caps how many DISCOVERs can have a ping-check outstanding at once. Without
# this, making ping-check non-blocking for the main pool (see _handle_discover)
# would just move the unbounded backlog from "blocked main-pool threads" to
# "an ever-growing queue inside _ping_executor" under a DISCOVER flood.
_PING_INFLIGHT_MAX = 64
_ping_inflight = threading.Semaphore(_PING_INFLIGHT_MAX)


def _shutdown_ping_executor():
    _ping_executor.shutdown(wait=False)


atexit.register(_shutdown_ping_executor)


def _icmp_checksum(data):
    if len(data) % 2:
        data += b'\x00'
    s = sum(struct.unpack("!%dH" % (len(data) // 2), data))
    s = (s >> 16) + (s & 0xffff)
    s += (s >> 16)
    return (~s) & 0xffff


# Identifier shared by all echo requests this process sends; sequence number
# is unique per request so concurrent ping_check() calls (up to 4, see
# _ping_executor) can tell their own reply apart from one another -- every
# raw ICMP socket on the host receives a copy of all ICMP traffic, not just
# replies to what it sent.

_icmp_id = os.getpid() & 0xFFFF
_icmp_seq_counter = itertools.count(1)


def _icmp_ping(ip, timeout):
    seq = next(_icmp_seq_counter) & 0xFFFF
    payload = struct.pack("!d", time.time())
    header = struct.pack("!BBHHH", 8, 0, 0, _icmp_id, seq)
    chksum = _icmp_checksum(header + payload)
    packet = struct.pack("!BBHHH", 8, 0, chksum, _icmp_id, seq) + payload

    with socket.socket(socket.AF_INET, socket.SOCK_RAW,
                       socket.IPPROTO_ICMP) as sock:
        sock.sendto(packet, (ip, 0))
        deadline = time.time() + timeout
        while True:
            remaining = deadline - time.time()
            if remaining <= 0:
                return False
            sock.settimeout(remaining)
            try:
                reply, _addr = sock.recvfrom(1024)
            except socket.timeout:
                return False
            ip_header_len = (reply[0] & 0x0F) * 4
            icmp_reply = reply[ip_header_len:ip_header_len + 8]
            if len(icmp_reply) < 8:
                continue
            r_type, _r_code, _r_chksum, r_id, r_seq = struct.unpack("!BBHHH",
                                                                    icmp_reply)
            if (r_type == 0 and r_id == _icmp_id and r_seq == seq
                    and _addr[0] == ip):
                return True


def ping_check(ip, timeout=1):
    now = time.time()
    with _ping_cache_lock:
        entry = _ping_cache.get(ip)
        if entry and entry[1] > now:
            return entry[0]
        for k in list(_ping_cache.keys()):
            if _ping_cache[k][1] <= now:
                del _ping_cache[k]
    try:
        alive = _icmp_ping(ip, timeout)
    except PermissionError:
        log.warning("ICMP raw socket denied, using ping -fallback")
        try:
            result = subprocess.run(
                ["ping", "-c", "1", "-W", str(timeout), "-q", ip],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=timeout + 0.5,
            )
            alive = result.returncode == 0
        except Exception:
            alive = False
    except Exception:
        alive = False
    with _ping_cache_lock:
        _ping_cache[ip] = (alive, now + _PING_CACHE_TTL)
    return alive

# =============================================================================
# DHCP SERVER
# =============================================================================


class DHCPServer:
    MAX_INFLIGHT = 256

    def __init__(self, interface, config, lease_manager):
        self.interface = interface
        self.config = config
        self.leases = lease_manager
        self.server_ip = config.server_id or config.routers
        if not self.server_ip:
            raise ValueError("DHCPServer: neither server-identifier "
                             "nor routers configured")
        self.broadcast_ip = config.broadcast or BROADCAST_ADDR
        self.running = True
        self.sock = None
        self._pending = collections.OrderedDict()
        self._pending_lock = threading.Lock()
        self._thread_pool = ThreadPoolExecutor(max_workers=32)
        self._inflight = threading.Semaphore(self.MAX_INFLIGHT)
        self._dropped = 0
        self._config_lock = threading.RLock()
        self._shutdown = threading.Event()
        self._cleanup_thread = None
        self.exit_code = 0

    def apply_config(self, new_config):
        with self._config_lock:
            new_pool = LeaseManager._compute_pool(new_config)
            with self.leases.lock:
                self.config = new_config
                self.leases.config = new_config
                self.leases.pool = new_pool
                self.leases.pool_list = LeaseManager._compute_pools(new_config)
                self.leases.quarantine_duration = new_config.abandon_lease_time
                # Remove leases whose IP is no longer in the new pool so the
                # lease table stays consistent after a range change.
                stale = [ip for ip in list(self.leases.leases)
                         if ip not in new_pool
                         and ip not in new_config.static_hosts.values()]
                for ip in stale:
                    log.info("Removing lease %.15s (outside new pool)", ip)
                    del self.leases.leases[ip]
                stale_resv = [
                    ip for ip, (mac, _) in self.leases._reservations.items()
                    if mac in new_config.static_hosts
                    or ip not in self.leases._eligible_addresses(mac)
                ]
                for ip in stale_resv:
                    del self.leases._reservations[ip]
                snapshot = dict(self.leases.leases) if stale else None
            self.server_ip = new_config.server_id or new_config.routers
            self.broadcast_ip = new_config.broadcast or BROADCAST_ADDR

        if snapshot is not None:
            self.leases._save_snapshot(snapshot)

    def _check_interface(self):
        # Warn only: the daemon keeps listening and serves once the LAN is back
        try:
            with open(f"/sys/class/net/{self.interface}/operstate") as state:
                link_up = state.read().strip() == "up"
        except OSError:
            link_up = False
        if not link_up:
            log.warning("Interface %.15s not UP -alert", self.interface)
        try:
            # 0x8915 is SIOCGIFADDR: it fails when the interface has no IPv4
            fcntl.ioctl(self.sock, 0x8915,
                        struct.pack("256s", self.interface.encode()))
        except OSError:
            log.warning("Interface %.15s has no IPv4 -alert", self.interface)

    def start(self):
        if not self.interface:
            log.error("No interface configured -abort")
            sys.exit(1)

        try:
            self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            self.sock.bind(("", DHCP_SERVER_PORT))
        except OSError as exc:
            if exc.errno == errno.EADDRINUSE:
                log.error("UDP port %d occupied -abort", DHCP_SERVER_PORT)
            else:
                log.error("Cannot bind UDP port %d -abort", DHCP_SERVER_PORT)
            sys.exit(1)

        try:
            self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE,
                                 self.interface.encode() + b"\0")
        except (OSError, AttributeError):
            log.warning("UDP bind to %s failed -alert", self.interface)

        try:
            self.raw_sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW,
                                          socket.htons(ETH_P_IP))
            self.raw_sock.bind((self.interface, 0))
            _attach_dhcp_bpf(self.raw_sock)
            # shutdown poll only, see README, Fixed values
            self.raw_sock.settimeout(5.0)
        except OSError:
            log.error("Raw socket failed on %.15s -abort", self.interface)
            sys.exit(1)

        self._check_interface()
        log.info("Listening on %s (DHCP port %d)",
                 self.interface, DHCP_SERVER_PORT)

        self._cleanup_thread = threading.Thread(target=self._cleanup_loop,
                                                daemon=True)
        self._cleanup_thread.start()

        while self.running:
            try:
                frame, _ = self.raw_sock.recvfrom(65535)
            except socket.timeout:
                # A removed interface only shows as a lost socket binding
                if self.raw_sock.getsockname()[0] == self.interface:
                    continue
                log.error("Interface %.15s lost -abort", self.interface)
                self.exit_code = 1
                break
            except OSError as exc:
                if exc.errno == errno.ENETDOWN:
                    log.warning("Interface %.15s down -alert", self.interface)
                    continue
                log.error("Raw socket failed on %.15s -abort", self.interface)
                self.exit_code = 1
                break

            if len(frame) < 14:
                continue
            ethertype = struct.unpack_from("!H", frame, 12)[0]
            if ethertype != ETH_P_IP:
                continue

            ip_start = 14
            if len(frame) < ip_start + 20:
                continue
            ip_ihl = (frame[ip_start] & 0x0F) * 4
            ip_proto = frame[ip_start + 9]
            if ip_proto != 17:
                continue

            udp_start = ip_start + ip_ihl
            if len(frame) < udp_start + 8:
                continue
            udp_dst = struct.unpack_from("!H", frame, udp_start + 2)[0]
            if udp_dst != DHCP_SERVER_PORT:
                continue

            dhcp_start = udp_start + 8
            data = frame[dhcp_start:]
            if len(data) < 240:
                continue

            src_mac = mac_bytes_to_str(frame[6:12])
            src_ip = bytes_to_ip(frame[ip_start + 12:ip_start + 16])

            if not self._inflight.acquire(blocking=False):
                self._dropped += 1
                if self._dropped % 100 == 1:
                    log.warning("Worker backlog full, %d dropped -alert",
                                self._dropped)
                continue
            try:
                self._thread_pool.submit(self._handle_packet, data, src_mac,
                                         src_ip)
            except RuntimeError:
                self._inflight.release()

    def _handle_packet(self, data, src_mac, src_ip):
        try:
            self._handle(data, src_mac, src_ip)
        except Exception as err:
            log.info("%.17s discarded: %s -skip", src_mac,
                     _discard_reason(err))
        finally:
            self._inflight.release()

    def stop(self):
        self.running = False
        self._shutdown.set()
        if self._cleanup_thread is not None:
            self._cleanup_thread.join(timeout=5)
        # Wait for in-flight worker tasks to finish before closing the
        # sockets they may still be using to send responses and persist
        # leases. This guarantees no worker can still be writing to the
        # leases file once this returns.
        self._thread_pool.shutdown(wait=True)
        if hasattr(self, 'raw_sock') and self.raw_sock:
            self.raw_sock.close()
        if self.sock:
            self.sock.close()
        log.info("pydhcpd stopped")

    def _cleanup_loop(self):
        while self.running:
            with self._config_lock:
                interval = self.config.cleanup_interval
            if self._shutdown.wait(interval):
                return
            # Disk full, read-only or no permission: no lease can be saved,
            # so no client gets an ACK. Stop instead of running unusable.
            leases_error = leases_write_error(self.leases.path)
            if leases_error:
                log.error("%s: %s -abort",
                          os.path.basename(self.leases.path), leases_error)
                self.exit_code = 1
                self.running = False
                return
            try:
                self.leases.cleanup_expired()
            except OSError:
                log.warning("Cannot save the lease cleanup -alert")

    def _handle(self, data, src_mac, src_ip):
        pkt = parse_packet(data)
        if not pkt:
            return

        dhcp_giaddr = pkt.get("giaddr", "0.0.0.0")

        if dhcp_giaddr == "0.0.0.0":
            if pkt["chaddr"] != src_mac:
                log.warning("Spoofed chaddr from %.17s -alert", src_mac)
                return
        else:
            # Relayed traffic: a genuine relay agent increments hops and
            # sources the frame from giaddr itself. Reject anything else, so
            # the server cannot be steered into replying to an arbitrary
            # giaddr (UDP reflection) nor used to bypass the chaddr check above.
            if pkt.get("hops", 0) < 1 or dhcp_giaddr != src_ip:
                log.warning("Spoofed relay from %.15s -alert", src_ip)
                return

        mac = pkt["chaddr"]
        hostname = pkt["hostname"] or ""
        msg_type = pkt["msg_type"]
        log_hostname = hostname if hostname else "<no hostname>"

        if msg_type == MSG_DISCOVER:
            self._handle_discover(pkt, mac, hostname, log_hostname)

        elif msg_type == MSG_REQUEST:
            self._handle_request(pkt, mac, hostname, log_hostname)

        elif msg_type == MSG_DECLINE:
            with self._config_lock:
                config_deny_declines = self.config.deny_declines

            sid_opt = pkt["options"].get(OPT_SERVER_ID, b"")
            wrong_server = (
                len(sid_opt) == 4 and bytes_to_ip(sid_opt) != self.server_ip)
            if config_deny_declines or wrong_server:
                log.info("DECLINE from %.17s ignored -skip", mac)
            else:
                # RFC 2131 4.4.5: the declined address travels in the
                # requested-ip option (falling back to ciaddr). Only act on it
                # when it is actually leased to this client, so a forged
                # DECLINE cannot quarantine an address belonging to someone
                # else.
                declined_ip = pkt.get("requested_ip", "0.0.0.0")
                if declined_ip == "0.0.0.0":
                    declined_ip = pkt.get("ciaddr", "0.0.0.0")
                if self.leases.release_owned(mac, declined_ip, decline=True):
                    log.info("DECLINE %.17s %.15s quarantined", mac,
                             declined_ip)
                else:
                    log.info("DECLINE from %.17s not owned -skip", mac)

        elif msg_type == MSG_RELEASE:
            # RFC 2131 4.4.4: honour RELEASE only from the current lease
            # holder. ciaddr must carry the client's address and, when present,
            # the server-identifier must point at us. Prevents a forged RELEASE
            # from freeing another client's lease.
            ciaddr = pkt.get("ciaddr", "0.0.0.0")
            sid_opt = pkt["options"].get(OPT_SERVER_ID, b"")
            if len(sid_opt) == 4 and bytes_to_ip(sid_opt) != self.server_ip:
                log.info("RELEASE wrong server, %.17s -skip", mac)
            elif ciaddr == "0.0.0.0":
                log.info("RELEASE from %.17s no ciaddr -skip", mac)
            elif self.leases.release_owned(mac, ciaddr):
                log.info("RELEASE from %.17s: %.15s", mac, ciaddr)
            else:
                log.info("RELEASE from %.17s not owned -skip", mac)

        elif msg_type == MSG_INFORM:
            # A client may leave ciaddr empty: use its source address.
            if pkt["ciaddr"] == "0.0.0.0":
                pkt["ciaddr"] = src_ip
            self._handle_inform(pkt, mac, hostname, log_hostname)

        else:
            log.info("Unknown msg %d from %.17s -skip", msg_type, mac)

    def _handle_inform(self, pkt, mac, hostname, log_hostname):
        _log_client_message("INFORM", mac, log_hostname)
        if pkt["ciaddr"] == "0.0.0.0":
            return
        use_broadcast = self._should_broadcast(pkt)

        with self._config_lock:
            config_snapshot = self.config

        # lease_time=None: RFC 2131 forbids a lease time in an ACK replying
        # to an INFORM, since INFORM never allocates a lease. build_packet
        # itself checks netmask/MAC validity and logs+returns b"" on failure.
        reply = build_packet(MSG_ACK, pkt["xid"], mac, "0.0.0.0",
                             self.server_ip, config_snapshot, None,
                             broadcast=use_broadcast,
                             client_id=pkt["options"].get(OPT_CLIENT_ID, b""),
                             giaddr=pkt.get("giaddr", "0.0.0.0"))
        if reply:
            self._send(reply, giaddr=pkt.get("giaddr", "0.0.0.0"),
                       ciaddr=pkt.get("ciaddr", "0.0.0.0"))

    def _handle_discover(self, pkt, mac, hostname, log_hostname):
        _log_client_message("DISCOVER", mac, log_hostname)

        xid_hex = (pkt["xid"].hex(), mac, pkt.get("giaddr", "0.0.0.0"))
        with self._pending_lock:
            pending_ip = self._pending.get(xid_hex)

        with self._config_lock:
            config_snapshot = self.config
            config_deny_duplicates = config_snapshot.deny_duplicates
            config_ping_check = config_snapshot.ping_check
            config_ping_timeout = config_snapshot.ping_timeout

        if (config_deny_duplicates
                and not config_snapshot.static_hosts.get(mac)):
            with self.leases.lock:
                existing = self.leases.get_by_mac(mac)
                eligible_addrs = self.leases._eligible_addresses(mac)
                if existing and existing.ip in eligible_addrs:
                    offered_ip = existing.ip
                    self.leases._reserve_locked(offered_ip, mac, time.time())
                    lease_time = self.leases.pool_lease_for(mac)
                    alloc_reason = None
                else:
                    (offered_ip, lease_time,
                     alloc_reason) = self.leases.allocate(
                        mac, hostname, hint_ip=pkt.get("requested_ip"),
                        persist=False, provisional=True,
                        pending_ip=pending_ip)
        else:
            offered_ip, lease_time, alloc_reason = self.leases.allocate(
                mac, hostname, hint_ip=pkt.get("requested_ip"),
                persist=False, provisional=True,
                pending_ip=pending_ip)

        if not offered_ip:
            if alloc_reason and "blockdhcp" in alloc_reason:
                log.info("Blocked %.17s -skip", mac)
            else:
                log.info("No IP for %.17s -skip", mac)
            return

        is_static = bool(self.leases.get_static(mac))
        existing_lease = self.leases.get_by_mac(mac)
        is_own_ip = existing_lease and existing_lease.ip == offered_ip

        def _send_offer():
            with self._config_lock, self.leases.lock:
                fixed = self.config.static_hosts.get(mac)
                if fixed:
                    if fixed != offered_ip:
                        return
                    duration = self.config.default_lease
                else:
                    owner, _ = self.leases._reservations.get(
                        offered_ip, (None, 0))
                    now = time.time()
                    if (owner != mac or
                            self.leases._quarantine.get(offered_ip, 0) > now):
                        return
                    self.leases._reserve_locked(offered_ip, mac, now)
                    duration = self.leases.pool_lease_for(mac)

                with self._pending_lock:
                    self._pending[xid_hex] = offered_ip
                    if len(self._pending) > 1024:
                        self._pending.popitem(last=False)

                use_broadcast = self._should_broadcast(pkt)
                reply = build_packet(MSG_OFFER, pkt["xid"], mac, offered_ip,
                                     self.server_ip, self.config,
                                     duration, broadcast=use_broadcast,
                                     client_id=pkt["options"].get(
                                         OPT_CLIENT_ID, b""),
                                     giaddr=pkt.get("giaddr", "0.0.0.0"))
                if reply:
                    self._send(reply, giaddr=pkt.get("giaddr", "0.0.0.0"),
                               ciaddr=pkt.get("ciaddr", "0.0.0.0"))
                    log.info("OFFER %.17s → %.15s", mac, offered_ip)

        if config_ping_check and not is_static and not is_own_ip:
            if _ping_inflight.acquire(blocking=False):
                def _on_ping_done(future):
                    try:
                        alive = future.result()
                    except Exception:
                        alive = False
                    finally:
                        _ping_inflight.release()
                    if alive:
                        log.info("PING-CHECK %.15s in use -skip", offered_ip)
                        self.leases.quarantine_ip(offered_ip)
                        self.leases.release_reservation_owned(mac, offered_ip)
                        return
                    _send_offer()

                # Submit and return immediately: this frees the calling main-
                # pool worker right away instead of blocking it on the ping
                # for up to ping-timeout seconds. _on_ping_done runs on the
                # ping executor's own thread once the ping finishes, and does
                # the send/quarantine.
                future = _ping_executor.submit(ping_check, offered_ip,
                                               config_ping_timeout)
                future.add_done_callback(_on_ping_done)
                return
            else:
                # Ping subsystem saturated: fail open rather than blocking
                # (or dropping) the DISCOVER — an occasional missed conflict
                # check is far cheaper than starving the main pool.
                log.info("Ping-check full, %.15s no check -skip", offered_ip)

        _send_offer()

    def _handle_request(self, pkt, mac, hostname, log_hostname):
        _log_client_message("REQUEST", mac, log_hostname)

        requested = pkt["requested_ip"]
        ciaddr = pkt["ciaddr"]
        xid_key = (pkt["xid"].hex(), mac, pkt.get("giaddr", "0.0.0.0"))

        if requested and requested != "0.0.0.0":
            target_ip = requested
        elif ciaddr and ciaddr != "0.0.0.0":
            target_ip = ciaddr
        else:
            # RFC 2131 section 4.3.2 requires option 50 or ciaddr.
            log.info("REQUEST from %.17s no ciaddr -skip", mac)
            return

        server_id_opt = pkt["options"].get(OPT_SERVER_ID, b"")
        if len(server_id_opt) == 4:
            selected_server = bytes_to_ip(server_id_opt)
            if selected_server != self.server_ip:
                log.info("REQUEST wrong server, %.17s -skip", mac)
                return

        with self._config_lock:
            config_snapshot = self.config
            server_ip_snapshot = self.server_ip
            config_auth = config_snapshot.authoritative

        with self._pending_lock:
            pending_ip = self._pending.get(xid_key)
        if pending_ip and target_ip and target_ip != pending_ip:
            if not config_auth:
                # The offer stays: the client may repeat this REQUEST.
                log.info("REQUEST %s ignored: not authoritative", mac)
                return
            # Drop the stale offer: the client will restart with a new xid.
            with self._pending_lock:
                self._pending.pop(xid_key, None)
            self._send_nak(pkt, mac, "Requested IP does not match offer")
            return

        if target_ip:
            static_ip = self.leases.get_static(mac)
            if static_ip and target_ip != static_ip:
                if config_auth:
                    self._send_nak(pkt, mac, "Not authorized for this IP")
                else:
                    log.info("REQUEST %s ignored: not authoritative", mac)
                return

        offered_ip, lease_time, alloc_reason = self.leases.allocate(
            mac, hostname, requested_ip=target_ip)

        if not offered_ip:
            if config_auth:
                self._send_nak(pkt, mac, alloc_reason or
                               "No address available")
            else:
                # RFC 2131: a non-authoritative server should not NAK a client
                # whose requested IP it cannot itself confirm/allocate — the
                # lease may be valid and issued by another DHCP server on the
                # segment. Stay silent instead of forcing the client to drop
                # it.
                log.info("REQUEST failed for %.17s -skip", mac)
            return

        with self._pending_lock:
            self._pending.pop(xid_key, None)

        use_broadcast = self._should_broadcast(pkt)
        reply = build_packet(MSG_ACK, pkt["xid"], mac, offered_ip,
                             server_ip_snapshot, config_snapshot, lease_time,
                             broadcast=use_broadcast,
                             client_id=pkt["options"].get(OPT_CLIENT_ID, b""),
                             giaddr=pkt.get("giaddr", "0.0.0.0"))
        if reply:
            self._send(reply, giaddr=pkt.get("giaddr", "0.0.0.0"),
                       ciaddr=pkt.get("ciaddr", "0.0.0.0"))
            log.info("ACK %.17s → %.15s lease %ds", mac, offered_ip,
                     lease_time)

    def _send_nak(self, pkt, mac, reason=None):
        nak = bytearray(236)
        nak[0] = 2
        nak[1] = 1
        nak[2] = 6
        nak[4:8] = pkt["xid"]
        nak[10:12] = struct.pack("!H", 0x8000)
        nak[24:28] = ip_to_bytes(pkt.get("giaddr", "0.0.0.0"))
        mac_bytes = mac_str_to_bytes(mac)
        if mac_bytes is None:
            log.info("Invalid MAC %.17s -skip", mac)
            return
        nak[28:34] = mac_bytes
        opts = bytearray(DHCP_MAGIC)
        opts += bytes([OPT_MSG_TYPE, 1, MSG_NAK])
        opts += bytes([OPT_SERVER_ID, 4]) + ip_to_bytes(self.server_ip)
        if reason:
            msg = reason.encode("ascii", errors="replace")[:255]
            opts += bytes([OPT_MESSAGE, len(msg)]) + msg
        _append_client_id(opts, pkt["options"].get(OPT_CLIENT_ID, b""))
        opts.append(OPT_END)
        self._send(_pad_to_min_bootp(bytes(nak) + bytes(opts)),
                   giaddr=pkt.get("giaddr", "0.0.0.0"),
                   ciaddr="0.0.0.0")
        log.info("NAK %s %s", mac,
                 (reason or "").replace("does not match", "differs from"))

    @staticmethod
    def _should_broadcast(pkt):
        return bool(pkt.get("flags", 0) & 0x8000)

    def _send(self, data, giaddr="0.0.0.0", ciaddr="0.0.0.0"):
        if giaddr and giaddr != "0.0.0.0":
            dest = (giaddr, DHCP_SERVER_PORT)
        elif ciaddr and ciaddr != "0.0.0.0":
            dest = (ciaddr, DHCP_CLIENT_PORT)
        else:
            dest = (self.broadcast_ip, DHCP_CLIENT_PORT)
        try:
            self.sock.sendto(data, dest)
        except OSError:
            log.warning("reply to %s not sent -alert", dest[0])

# =============================================================================
# PID / SIGNAL
# =============================================================================


def _discard_reason(err):
    """Plain-language reason for a request the daemon could not process."""
    if isinstance(err, (KeyError, IndexError)):
        return "missing field"
    if isinstance(err, (ValueError, TypeError)):
        return "invalid value"
    if isinstance(err, struct.error):
        return "truncated packet"
    return "unexpected data"


def leases_write_error(path):
    """Return why the lease directory cannot be written, or None."""
    try:
        fd, tmp = tempfile.mkstemp(prefix=os.path.basename(path) + ".",
                                   dir=os.path.dirname(path) or ".")
        try:
            os.write(fd, b"\n")
            os.fsync(fd)
        finally:
            os.close(fd)
            os.unlink(tmp)
    except OSError as err:
        return err.strerror or str(err)
    return None


def write_pid(path):
    # An exclusive lock, not the PID, is what proves a live instance: a
    # recycled PID or a foreign process cannot hold it. The descriptor is
    # returned so the caller keeps it open for the whole run; the kernel
    # releases the lock when the process ends, however it ends. The file
    # itself is never removed, so every instance locks the same inode.
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        os.close(fd)
        log.error("pydhcpd already running -abort")
        sys.exit(1)
    os.ftruncate(fd, 0)
    os.write(fd, str(os.getpid()).encode())
    return fd


def test_config(config_path):
    try:
        config = DHCPConfig()
        config.load(config_path)
        # server-identifier is mandatory to start the daemon (checked in
        # main()); validate it here too so -t does not report OK on a config
        # that would then fail at real startup.
        if not config.server_id:
            log.error("server-identifier missing in config -abort")
            return False
        log.info("Configuration OK: %d static hosts, %d blocked MACs",
                 len(config.static_hosts), len(config.blocked_macs))
        return True
    except ConfigError as e:
        log_config_error(e, log.error, "-abort")
        return False

# =============================================================================
# MAIN
# =============================================================================


def main():
    if len(sys.argv) > 1 and sys.argv[1] in ("-t", "--test"):
        test_path = parse_defaults(PYDHCP_ENV)["conf"]
        if "-cf" in sys.argv:
            cf_idx = sys.argv.index("-cf")
            if cf_idx + 1 < len(sys.argv):
                test_path = sys.argv[cf_idx + 1]
        sys.exit(0 if test_config(test_path) else 1)

    os.makedirs(BASE_DIR, exist_ok=True)

    defaults = parse_defaults(PYDHCP_ENV)
    global _PING_CACHE_TTL
    _PING_CACHE_TTL = defaults["ping_cache_ttl"]
    interface = defaults["interface"]
    if not interface:
        log.error("No interface defined (INTERFACESv4) -abort")
        sys.exit(1)
    if not os.path.isdir(f"/sys/class/net/{interface}"):
        log.error("Interface %.15s missing -abort", interface)
        sys.exit(1)

    config = DHCPConfig()
    try:
        config.load(defaults["conf"])
    except ConfigError as e:
        log_config_error(e, log.error, "-abort")
        sys.exit(1)

    if not config.server_id:
        log.error("server-identifier missing in config -abort")
        sys.exit(1)

    # Held, never closed: closing it would drop the lock that identifies
    # this instance to the init script. Taken before LeaseManager, whose
    # constructor already prunes and rewrites the shared lease file: a second
    # instance must be rejected before it can touch the data of the live one.
    pid_fd = write_pid(defaults["pid"])  # noqa: F841

    leases_error = leases_write_error(defaults["leases"])
    if leases_error:
        log.error("%s: %s -abort",
                  os.path.basename(defaults["leases"]), leases_error)
        sys.exit(1)

    lease_mgr = LeaseManager(defaults["leases"], config,
                             daemon_user=defaults["user"],
                             daemon_group=defaults["group"],
                             quarantine_duration=config.abandon_lease_time,
                             rate_limit_window=defaults["rate_limit_window"],
                             rate_limit_max=defaults["rate_limit_max"],
                             reservation_ttl=defaults["reservation_ttl"])
    server = DHCPServer(interface, config, lease_mgr)

    def signal_shutdown(signum, frame):
        log.info("Signal %d received, shutting down...", signum)
        server.running = False

    def reload_config(signum, frame):
        for h in logging.getLogger().handlers:
            if isinstance(h, logging.FileHandler):
                try:
                    h.setStream(h._open()).close()
                except OSError:
                    log.warning("cannot reopen pydhcp.log -alert")
        log.info("SIGHUP received — reloading configuration...")
        try:
            new_config = DHCPConfig()
            new_config.load(defaults["conf"])
            if not new_config.server_id:
                log.warning("Reload failed, no server-id -fallback")
                return
            server.apply_config(new_config)
            log.info("reloaded: %d hosts, %d blocked, %d pool IPs",
                     len(new_config.static_hosts),
                     len(new_config.blocked_macs),
                     len(server.leases.pool))
        except ConfigError as e:
            log_config_error(e, log.warning, "-fallback")
        except Exception:
            log.warning("Reload failed -fallback")

    signal.signal(signal.SIGTERM, signal_shutdown)
    signal.signal(signal.SIGINT,  signal_shutdown)
    signal.signal(signal.SIGHUP,  reload_config)

    log.info("pydhcpd started (pid %d)", os.getpid())
    log.info("interface %s", interface)
    try:
        server.start()
    finally:
        server.stop()
    sys.exit(server.exit_code)


if __name__ == "__main__":
    main()
