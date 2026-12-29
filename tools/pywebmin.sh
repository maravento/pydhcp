#!/bin/bash
# maravento.com
#
################################################################################
#
# pywebmin -- PyDHCP module installer for Webmin
# FILE: tools/pywebmin.sh
#
# USAGE:
# COMMAND                            ACTION
# sudo bash pywebmin.sh              Interactive menu
# sudo bash pywebmin.sh --install    Install the module
# sudo bash pywebmin.sh --uninstall  Uninstall the module
# sudo bash pywebmin.sh -h           Show this help
# sudo bash pywebmin.sh --help       Show this help
#
# Webmin is required by the module.
# --install offers to install Webmin when it is missing.
#
# LOG: pywebmin.log, in the directory containing this script
#
################################################################################

set -euo pipefail

# root check
if [ "$(id -u)" != "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# Help exits before logging
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --install    Install PyDHCP Webmin module"
    echo "  --uninstall  Uninstall PyDHCP Webmin module"
    echo "  -h, --help   Show this help message"
    echo ""
    echo "If no option is provided, interactive menu will be shown"
    echo ""
    echo "Examples:"
    echo "  $0 --install"
    echo "  $0 --uninstall"
    echo "  $0"
    echo ""
}

case "${1:-}" in
    -h|--help)
        show_usage
        exit 0
        ;;
esac

# logging
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log_file="${script_dir}/pywebmin.log"
{ > "$log_file"; } 2>/dev/null || true
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}
info() { log "INFO: $*"; }
warn() { log "WARNING: $*"; }
err()  { log "ERROR: $*"; }
abort() { err "$*"; exit 1; }

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || abort "cannot open $(basename "$script_lock") -abort"
exec 200>"$script_lock"
if ! flock -n 200; then
    abort "script $(basename "$0") is already running -abort"
fi

# start
log "INFO: pywebmin start..."

# dependencies
if ! command -v awk >/dev/null 2>&1; then
    abort "awk is not installed -abort"
fi
for dep_pkg in coreutils util-linux systemd grep sed ncurses-bin perl; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        abort "dependency '$dep_pkg' is not installed -abort"
    fi
done

require_commands() {
    local command_name
    for command_name in "$@"; do
        if ! command -v "$command_name" >/dev/null 2>&1; then
            log "ERROR: missing command '$command_name' -abort"
            return 1
        fi
    done
}

require_webmin() {
    if [ ! -d /usr/share/webmin ] && [ ! -d /etc/webmin ]; then
        log "ERROR: Webmin is not installed on this system -abort"
        return 1
    fi
}

# check ipv4 interfaces
list_ifaces() {
    ip -br link show 2>/dev/null | awk '$1 != "lo" {sub(/@.*/, "", $1); printf "%s %s\n", $1, ($2 == "UP") ? "UP" : "DOWN"}'
}

list_ipv4_ifaces() {
    local iface state
    while read -r iface state; do
        [ "$state" = UP ] || continue
        if ip -4 -o addr show dev "$iface" scope global 2>/dev/null \
            | awk '$4 != "" {found=1} END {exit !found}'; then
            printf '%s\n' "$iface"
        fi
    done < <(list_ifaces)
}

check_ipv4_interfaces() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if [ -n "$(list_ipv4_ifaces)" ]; then
            return 0
        fi
        if (( attempt == 1 )); then
            log "INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no interface with IPv4 -abort"
    exit 1
}

# check internet
check_internet() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if getent hosts www.google.com >/dev/null 2>&1; then
            return 0
        fi
        if (( attempt == 1 )); then
            log "INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no internet connection -abort"
    exit 1
}

if [ ! -f "/etc/pydhcp/core/pydhcpd.py" ]; then
    abort "pydhcpd not installed; install it first -abort"
fi

# local_user detection
detect_local_user() {
    local uid_min uid_max
    local user uid best_user="" best_uid=999999

    uid_min=$(awk '/^UID_MIN/{print $2}' /etc/login.defs 2>/dev/null)
    uid_max=$(awk '/^UID_MAX/{print $2}' /etc/login.defs 2>/dev/null)
    uid_min=${uid_min:-1000}
    uid_max=${uid_max:-60000}

    while IFS=: read -r user _ uid _ _ _ shell; do
        [ "$user" = "root" ] && continue
        [ -z "$uid" ] && continue
        [ "$uid" -lt "$uid_min" ] && continue
        [ "$uid" -gt "$uid_max" ] && continue

        case "$shell" in
            */false|*/nologin) continue ;;
        esac

        id -nG "$user" 2>/dev/null | grep -qw sudo || continue

        if [ "$uid" -lt "$best_uid" ]; then
            best_uid="$uid"
            best_user="$user"
        fi
    done </etc/passwd

    [ -n "$best_user" ] || return 1
    echo "$best_user"
}

if ! local_user=$(detect_local_user); then
    abort "no local user; create one with sudo access -abort"
fi
info "using local user $local_user"

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

module_name="pydhcp"
module_dir="/usr/share/webmin/$module_name"
module_conf_dir="/etc/webmin/$module_name"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# Install the Webmin platform only after explicit confirmation.
webmin_usable() {
    [ -f /usr/share/webmin/web-lib.pl ] &&
        [ -f /usr/share/webmin/ui-lib.pl ] &&
        [ -d /etc/webmin ]
}

install_webmin() (
    local repo_url="https://raw.githubusercontent.com/webmin/webmin/master"
    local setup_script

    require_commands ip awk getent apt-get mktemp rm sh sleep || return 1
    check_ipv4_interfaces
    check_internet

    if ! command -v curl >/dev/null 2>&1; then
        if ! apt-get update -qq || ! apt-get install -y curl; then
            log "ERROR: cannot install curl for Webmin -abort"
            return 1
        fi
    fi

    setup_script=$(mktemp) || {
        log "ERROR: cannot create Webmin setup file -abort"
        return 1
    }
    trap 'rm -f -- "$setup_script"' EXIT

    if ! curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 10 --max-time 90 -o "$setup_script" \
        "$repo_url/webmin-setup-repo.sh"; then
        log "ERROR: cannot download Webmin repository setup -abort"
        return 1
    fi
    if ! sh "$setup_script" --force --install-packages=webmin </dev/null; then
        log "ERROR: cannot configure the Webmin APT repository -abort"
        return 1
    fi
    if ! apt-get install -y --install-recommends webmin; then
        log "ERROR: cannot install Webmin -abort"
        return 1
    fi
    if ! webmin_usable; then
        log "ERROR: Webmin installation files are incomplete -abort"
        return 1
    fi
)

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

install_module() {
    local answer
    require_commands dpkg-query || return 1
    if ! webmin_usable; then
        if [ "$(dpkg-query -W -f='${Status}' webmin 2>/dev/null)" = "install ok installed" ]; then
            log "ERROR: Webmin installation files are incomplete -abort"
            return 1
        fi
        log "INFO: PyDHCP requires Webmin, not installed"
        if ! read -r -p 'Add the official APT repository and install Webmin? [y/N]: ' answer ||
            [[ "$answer" != y && "$answer" != Y ]]; then
            log "INFO: aborted by user"
            return 0
        fi
        install_webmin || return 1
    fi

    for module_subdir in "$module_dir/images" "$module_dir/lang" "$module_dir/help" "$module_conf_dir"; do
        if ! mkdir -p "$module_subdir"; then
            abort "cannot create $module_subdir -abort"
        fi
    done
    unset module_subdir

    cat > "$module_dir/module.info" <<'EOF'
desc=PyDHCP Server
longdesc=Manage the pydhcpd DHCP server daemon
category=servers
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$module_dir/module.info.es" <<'EOF'
desc=Servidor PyDHCP
longdesc=Administra el demonio DHCP pydhcpd
category=servers
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$module_dir/lang/en" <<'EOF'
index_title=PyDHCP Server
index_status=Service Status
index_leases=Active Leases
index_config=Configuration
index_no_leases=No active leases found.
index_not_installed=pydhcpd is not installed. Run pysetup.sh first.
btn_start=Start
btn_stop=Stop
btn_restart=Restart
btn_reload=Reload
btn_save=Save Configuration
btn_refresh=Refresh
table_ip=IP Address
table_mac=MAC Address
table_hostname=Hostname
table_expires=Expires
table_binding=State
status_active=Active
status_inactive=Inactive
status_unknown=Unknown
config_title=Edit pydhcpd.conf
config_saved=Configuration saved. Reload the daemon to apply changes.
config_error=Error saving configuration.
config_syntax_error=Syntax error in configuration. Not saved.
EOF

    cat > "$module_dir/lang/es" <<'EOF'
index_title=Servidor PyDHCP
index_status=Estado del Servicio
index_leases=Concesiones Activas
index_config=Configuracion
index_no_leases=No se encontraron concesiones activas.
index_not_installed=pydhcpd no esta instalado. Ejecute pysetup.sh primero.
btn_start=Iniciar
btn_stop=Detener
btn_restart=Reiniciar
btn_reload=Recargar
btn_save=Guardar Configuracion
btn_refresh=Actualizar
table_ip=Direccion IP
table_mac=Direccion MAC
table_hostname=Nombre de host
table_expires=Expira
table_binding=Estado
status_active=Activo
status_inactive=Inactivo
status_unknown=Desconocido
config_title=Editar pydhcpd.conf
config_saved=Configuracion guardada. Recargue el demonio para aplicar los cambios.
config_error=Error al guardar la configuracion.
config_syntax_error=Error de sintaxis en la configuracion. No guardado.
EOF

    cat > "$module_dir/index.cgi" <<'INDEXCGI'
#!/usr/bin/perl
# PyDHCP Webmin module — main page
# FILE: pydhcp/index.cgi
use strict;
use warnings;
use POSIX qw(setsid strftime);
use Time::Local 'timegm';

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();
&ReadParse();

our ($module_name, %text, %in);
&load_language($module_name);

# Read paths from pydhcp.env (single source of truth -- see pydhcp.env's own header)
sub read_defaults {
    my $defaults_file = shift // "/etc/pydhcp/pydhcp.env";
    my %defaults;
    if (open(my $fh, '<', $defaults_file)) {
        while (<$fh>) {
            chomp;
            next if /^\s*#/ or not /=/;
            my ($key, $val) = split(/=/, $_, 2);
            $val =~ s/^\s+|\s+$//g;
            $val =~ s/^["']|["']$//g;
            $defaults{$key} = $val;
        }
        close($fh);
    }
    return \%defaults;
}

my $defaults = read_defaults();
my $DAEMON_BIN = $defaults->{DHCPDv4_SCRIPT} || "/etc/pydhcp/core/pydhcpd.py";
my $LEASES_FILE = $defaults->{PYDHCPD_LEASES} || "/etc/pydhcp/core/pydhcpd.leases";
my $SERVICE = "pydhcpd";

my $UH_MAC  = qr/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/;
my $UH_IPV4 = qr/^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$/;

# Per-install CSRF secret: a random value stored 0600 and embedded in every
# state-changing form, required back on submission. A cross-site attacker
# cannot read it, so it cannot forge a valid request.
sub csrf_token {
    our $module_config_directory;
    my $f = "$module_config_directory/.csrf_token";
    my $tok;
    if (open(my $fh, '<', $f)) { local $/; $tok = <$fh>; close($fh); $tok =~ s/\s+//g if defined $tok; }
    if (!$tok || $tok !~ /^[0-9a-f]{64}$/) {
        $tok = '';
        if (open(my $r, '<', '/dev/urandom')) {
            my $buf; binmode $r; read($r, $buf, 32); close($r);
            $tok = unpack('H*', $buf);
        }
        if (length($tok) != 64) {
            my @h = ('0'..'9','a'..'f');
            $tok = join('', map { $h[int(rand(16))] } 1..64);
        }
        my $old_umask = umask(0177);
        if (open(my $fh, '>', $f)) { print $fh $tok; close($fh); chmod 0600, $f; }
        umask($old_umask);
    }
    return $tok;
}
my $CSRF = &csrf_token();

if ($in{'action'}) {
    my $act = $in{'action'};
    # State-changing actions require POST and a valid CSRF token.
    if (($ENV{'REQUEST_METHOD'} || '') ne 'POST' || ($in{'token'} || '') ne $CSRF) {
        &redirect("index.cgi");
        exit 0;
    }
    if (fork() == 0) {
        setsid();
        open(STDOUT, '>', '/dev/null');
        open(STDERR, '>', '/dev/null');
        if ($act eq 'start') { system("systemctl", "start", $SERVICE); }
        elsif ($act eq 'stop') { system("systemctl", "stop", $SERVICE); }
        elsif ($act eq 'restart') { system("systemctl", "restart", $SERVICE); }
        elsif ($act eq 'reload') { system("systemctl", "reload", $SERVICE); }
        exit 0;
    }
    sleep 1;
    my $ts = time();
    &redirect("index.cgi?nocache=$ts");
    exit 0;
}

print "Cache-Control: no-cache, no-store, must-revalidate\r\n";
print "Pragma: no-cache\r\n";
print "Expires: Thu, 01 Jan 1970 00:00:00 GMT\r\n";

&ui_print_header(undef, $text{'index_title'}, "", undef, 0, 1);

print <<'EOCSS';
<style>
.pyd-section {
    margin: 20px 0;
    background: #fff;
    border: 1px solid #dee2e6;
    border-radius: 6px;
    overflow: hidden;
    box-shadow: 0 1px 3px rgba(0,0,0,0.08);
}
.pyd-section-title {
    background: linear-gradient(to bottom, #553c7b, #3b2a5a);
    padding: 10px 16px;
    font-weight: 600;
    font-size: 14px;
    border-bottom: 1px solid #2e2147;
    color: #fff;
}
.pyd-status-bar {
    display: flex;
    align-items: center;
    gap: 20px;
    padding: 14px 16px;
    flex-wrap: wrap;
}
.pyd-badge {
    display: inline-block;
    padding: 4px 14px;
    border-radius: 12px;
    font-size: 13px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.4px;
}
.pyd-active { background:#d4edda; color:#155724; border:1px solid #c3e6cb; }
.pyd-inactive { background:#f8d7da; color:#721c24; border:1px solid #f5c6cb; }
.pyd-unknown { background:#e2e3e5; color:#383d41; border:1px solid #d6d8db; }
.pyd-btn {
    padding: 6px 16px;
    border-radius: 4px;
    border: 1px solid transparent;
    cursor: pointer;
    font-size: 13px;
    font-weight: 500;
    transition: all 0.15s;
    text-decoration: none;
    display: inline-block;
}
.pyd-btn-start { background:#1e7e34; color:#fff; border-color:#1e7e34; }
.pyd-btn-start:hover { background:#17632a; }
.pyd-btn-stop { background:#a71d2a; color:#fff; border-color:#a71d2a; }
.pyd-btn-stop:hover { background:#8f1a24; }
.pyd-btn-restart { background:#cc9a06; color:#212529; border-color:#cc9a06; }
.pyd-btn-restart:hover { background:#a07d00; }
.pyd-btn-reload { background:#117a8b; color:#fff; border-color:#117a8b; }
.pyd-btn-reload:hover { background:#0c5460; }
.pyd-btn-refresh { background:#495057; color:#fff; border-color:#495057; }
.pyd-btn-refresh:hover { background:#343a40; }
.pyd-table {
    width: 100%;
    border-collapse: collapse;
}
.pyd-table th {
    background: #ced4da;
    padding: 10px 14px;
    text-align: left;
    font-weight: 600;
    font-size: 13px;
    border-bottom: 2px solid #dee2e6;
    color: inherit;
}
.pyd-table td {
    padding: 9px 14px;
    border-bottom: 1px solid #f1f3f5;
    font-size: 13px;
    color: inherit;
}
.pyd-table tr:last-child td { border-bottom: none; }
.pyd-table tr:hover td { background: #f8f9fa; }
.pyd-empty {
    padding: 20px 16px;
    color: #6c757d;
    font-style: italic;
    font-size: 13px;
}
.pyd-link {
    display: inline-block;
    margin: 14px 16px;
    font-size: 13px;
    color: #007bff;
    text-decoration: none;
}
.pyd-link:hover { text-decoration: underline; }
.pyd-warning {
    padding: 14px 16px;
    background: #fff3cd;
    color: #856404;
    border-left: 4px solid #ffeeba;
    font-size: 13px;
}
</style>
EOCSS

if (!-f $DAEMON_BIN) {
    print "<div class='pyd-section'><div class='pyd-warning'>$text{'index_not_installed'}</div></div>\n";
    &ui_print_footer();
    exit 0;
}

my $status_raw = '';
if (open(my $sfh, '-|', 'systemctl', 'is-active', $SERVICE)) {
    $status_raw = <$sfh> // '';
    close $sfh;
}
chomp $status_raw;
my ($status_label, $status_class);
if ($status_raw eq 'active') {
    $status_label = $text{'status_active'};
    $status_class = 'pyd-active';
} elsif ($status_raw eq 'inactive' || $status_raw eq 'failed') {
    $status_label = $text{'status_inactive'};
    $status_class = 'pyd-inactive';
} else {
    $status_label = $text{'status_unknown'};
    $status_class = 'pyd-unknown';
}

print "<div class='pyd-section'>\n";
print "<div class='pyd-section-title'>$text{'index_status'}</div>\n";
print "<div class='pyd-status-bar'>\n";
print "<span class='pyd-badge $status_class'>$status_label</span>\n";
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='start'><button type='submit' class='pyd-btn pyd-btn-start'>$text{'btn_start'}</button></form>\n";
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='stop'><button type='submit' class='pyd-btn pyd-btn-stop'>$text{'btn_stop'}</button></form>\n";
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='restart'><button type='submit' class='pyd-btn pyd-btn-restart'>$text{'btn_restart'}</button></form>\n";
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='reload'><button type='submit' class='pyd-btn pyd-btn-reload'>$text{'btn_reload'}</button></form>\n";
print "<a class='pyd-btn pyd-btn-refresh' href='index.cgi'>$text{'btn_refresh'}</a>\n";
print "</div></div>\n";

print "<div class='pyd-section'>\n";
print "<div class='pyd-section-title'>$text{'index_leases'}</div>\n";

my @leases = parse_active_leases($LEASES_FILE);
if (@leases) {
    print "<table class='pyd-table'>\n";
    print "<tr><th>$text{'table_ip'}</th><th>$text{'table_mac'}</th>";
    print "<th>$text{'table_hostname'}</th><th>$text{'table_expires'}</th>";
    print "<th>$text{'table_binding'}</th></tr>\n";
    for my $l (@leases) {
        my $ip = &html_escape($l->{ip});
        my $mac = &html_escape($l->{mac});
        my $host = length($l->{hostname})
            ? &html_escape($l->{hostname})
            : '<span style="color:#aaa">--</span>';
        my $ends = &html_escape($l->{ends});
        my $binding = &html_escape($l->{binding});
        print "<tr>";
        print "<td>$ip</td>";
        print "<td>$mac</td>";
        print "<td>$host</td>";
        print "<td>$ends</td>";
        print "<td>$binding</td>";
        print "</tr>\n";
    }
    print "</table>\n";
} else {
    print "<div class='pyd-empty'>$text{'index_no_leases'}</div>\n";
}

print "</div>\n";

print "<a class='pyd-link' href='config.cgi'>&#9881; $text{'index_config'}</a>\n";

&ui_print_footer();

sub html_escape {
    my ($s) = @_;
    return "" unless defined $s;
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g;
    $s =~ s/'/&#39;/g;
    return $s;
}

sub parse_active_leases {
    my ($file) = @_;
    my @result;
    return @result unless -f $file;
    open(my $fh, '<', $file) or return @result;
    my $raw = do { local $/; <$fh> };
    close($fh);

    my $now = time();

    while ($raw =~ /lease\s+([\d.]+)\s*\{(.*?)\}/gs) {
        my ($ip, $body) = ($1, $2);
        next unless $ip =~ $UH_IPV4;
        my ($mac) = $body =~ /hardware\s+ethernet\s+([\da-f:]+)\s*;/i;
        my ($hostname) = $body =~ /client-hostname\s+"([^"]+)"\s*;/;
        my ($ends_str) = $body =~ /ends\s+\d+\s+([\d\/]+\s[\d:]+)\s*;/;
        my ($binding) = $body =~ /binding\s+state\s+(\w+)\s*;/;
        next unless $mac && $ends_str;
        next unless $mac =~ $UH_MAC;

        # Convert ends date string to epoch
        my ($year, $month, $day, $hour, $min, $sec) =
            $ends_str =~ m{^(\d{4})/(\d{2})/(\d{2})\s+(\d{2}):(\d{2}):(\d{2})$};
        next unless defined $sec;
        my $ends_epoch = eval { timegm($sec, $min, $hour, $day, $month - 1, $year - 1900) };
        next unless defined $ends_epoch;

        next unless $ends_epoch > $now;

        push @result, {
            ip => $ip,
            mac => lc($mac),
            hostname => $hostname // '',
            ends => strftime('%Y/%m/%d %H:%M:%S', localtime($ends_epoch)),
            binding => $binding || 'active',
        };
    }
    return sort { my @a = split(/\./, $a->{ip}); my @b = split(/\./, $b->{ip}); $a[0]<=>$b[0] || $a[1]<=>$b[1] || $a[2]<=>$b[2] || $a[3]<=>$b[3] } @result;
}
INDEXCGI

    cat > "$module_dir/config.cgi" <<'CONFIGCGI'
#!/usr/bin/perl
# PyDHCP Webmin module — configuration
# FILE: pydhcp/config.cgi
use strict;
use warnings;
use File::Copy;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL O_NOFOLLOW);

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();
&ReadParse();

our ($module_name, %text, %in);
&load_language($module_name);

# Read paths from pydhcp.env (single source of truth -- see pydhcp.env's own header)
sub read_defaults {
    my $defaults_file = "/etc/pydhcp/pydhcp.env";
    my %defaults;
    if (open(my $fh, '<', $defaults_file)) {
        while (<$fh>) {
            chomp;
            next if /^\s*#/ or not /=/;
            my ($key, $val) = split(/=/, $_, 2);
            $val =~ s/^\s+|\s+$//g;
            $val =~ s/^["']|["']$//g;
            $defaults{$key} = $val;
        }
        close($fh);
    }
    return \%defaults;
}

my $defaults = read_defaults();
my $CONF_FILE = $defaults->{DHCPDv4_CONF} || "/etc/pydhcp/core/pydhcpd.conf";
my $DAEMON_BIN = $defaults->{DHCPDv4_SCRIPT} || "/etc/pydhcp/core/pydhcpd.py";

# Per-install CSRF secret (see index.cgi): unpredictable to a cross-site
# attacker and required back as a hidden field on save.
sub csrf_token {
    our $module_config_directory;
    my $f = "$module_config_directory/.csrf_token";
    my $tok;
    if (open(my $fh, '<', $f)) { local $/; $tok = <$fh>; close($fh); $tok =~ s/\s+//g if defined $tok; }
    if (!$tok || $tok !~ /^[0-9a-f]{64}$/) {
        $tok = '';
        if (open(my $r, '<', '/dev/urandom')) {
            my $buf; binmode $r; read($r, $buf, 32); close($r);
            $tok = unpack('H*', $buf);
        }
        if (length($tok) != 64) {
            my @h = ('0'..'9','a'..'f');
            $tok = join('', map { $h[int(rand(16))] } 1..64);
        }
        my $old_umask = umask(0177);
        if (open(my $fh, '>', $f)) { print $fh $tok; close($fh); chmod 0600, $f; }
        umask($old_umask);
    }
    return $tok;
}
my $CSRF = &csrf_token();

print "Cache-Control: no-cache, no-store, must-revalidate\r\n";
&ui_print_header(undef, $text{'config_title'}, "", undef, 0, 1);

my $message = "";

if (($in{'action'} || '') eq 'save' && defined $in{'conf_content'}) {
    my $method = $ENV{'REQUEST_METHOD'} || '';
    my $referer = $ENV{'HTTP_REFERER'} || '';
    my $server = $ENV{'SERVER_NAME'} || 'localhost';
    my $port = $ENV{'SERVER_PORT'} || '';
    my $origin = $port ? "${server}:${port}" : $server;

    if ($method ne 'POST') {
        $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>Request rejected (method not POST)</div>\n";
    } elsif (($in{'token'} || '') ne $CSRF) {
        $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>Request rejected (invalid or missing token)</div>\n";
    } elsif ($referer eq '' || $referer !~ m{^https?://\Q$origin\E/}i) {
        $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>Request rejected (invalid referer)</div>\n";
    } else {
        my $content = $in{'conf_content'};
        $content =~ s/\r\n/\n/g;

        my $tmpfile = $CONF_FILE . ".tmp";
        unlink($tmpfile) if -e $tmpfile && !-l $tmpfile;
        if (!-l $tmpfile && sysopen(my $fh, $tmpfile, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600)) {
            my $written = print $fh $content;
            $written = close($fh) && $written;

            # List-form system avoids any shell interpretation of the path.
            my $rc;
            open(my $saved_out, '>&', \*STDOUT);
            open(my $saved_err, '>&', \*STDERR);
            open(STDOUT, '>', '/dev/null');
            open(STDERR, '>', '/dev/null');
            $rc = system("/usr/bin/python3", "-I", $DAEMON_BIN, "-t", "-cf", $tmpfile);
            open(STDOUT, '>&', $saved_out);
            open(STDERR, '>&', $saved_err);
            if (!$written) {
                unlink($tmpfile);
                $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: cannot write config</div>\n";
            } elsif ($rc != 0) {
                unlink($tmpfile);
                $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_syntax_error'}</div>\n";
            } elsif (-l $CONF_FILE) {
                unlink($tmpfile);
                $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: refusing to write through symlink</div>\n";
            } else {
                my $backed_up = 1;
                if (-f $CONF_FILE) {
                    my $dest = "$CONF_FILE.webmin.bak";
                    if (-l $dest) {
                        $backed_up = 0;
                    } else {
                        $backed_up = copy($CONF_FILE, $dest);
                        chmod(0640, $dest);
                    }
                }
                my $gid = getgrnam('pydhcpd');
                if (!$backed_up) {
                    unlink($tmpfile);
                    $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: cannot back up config</div>\n";
                } elsif (!chown(0, defined $gid ? $gid : -1, $tmpfile)
                    || !chmod(0640, $tmpfile)) {
                    unlink($tmpfile);
                    $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: cannot set config permissions</div>\n";
                } elsif (rename($tmpfile, $CONF_FILE)) {
                    $message = "<div style='margin:10px 0;padding:10px 14px;background:#d4edda;color:#155724;border-radius:4px;border:1px solid #c3e6cb;font-size:13px;'>$text{'config_saved'}</div>\n";
                } else {
                    unlink($tmpfile);
                    $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: rename failed</div>\n";
                }
            }
        } else {
            $message = "<div style='margin:10px 0;padding:10px 14px;background:#f8d7da;color:#721c24;border-radius:4px;border:1px solid #f5c6cb;font-size:13px;'>$text{'config_error'}: $!</div>\n";
        }
    }
}

my $conf_content = "";
if (-f $CONF_FILE) {
    open(my $fh, '<', $CONF_FILE) or die "Cannot open $CONF_FILE: $!";
    $conf_content = do { local $/; <$fh> };
    close($fh);
}

(my $escaped = $conf_content) =~ s/&/&amp;/g;
$escaped =~ s/</&lt;/g;
$escaped =~ s/>/&gt;/g;

print $message;
print <<EOFORM;
<form method="post" action="config.cgi">
<input type="hidden" name="action" value="save">
<input type="hidden" name="token" value="$CSRF">
<textarea name="conf_content"
    style="width:100%;height:520px;font-family:monospace;font-size:13px;
           padding:10px;border:1px solid #ced4da;border-radius:4px;
           background:#fdfdfd;color:inherit;resize:vertical;">$escaped</textarea>
<br>
<input type="submit" value="$text{'btn_save'}"
    style="margin-top:10px;padding:8px 22px;background:#28a745;color:#fff;
           border:none;border-radius:4px;cursor:pointer;font-size:14px;font-weight:500;">
&nbsp;
<a href="index.cgi"
    style="padding:8px 18px;background:#6c757d;color:#fff;border-radius:4px;
           text-decoration:none;font-size:14px;font-weight:500;">&#8592; Back</a>
</form>
EOFORM

&ui_print_footer("index.cgi", $text{'index_title'});
CONFIGCGI

    cat > "$module_dir/help/intro.en.html" <<'EOF'
<header>PyDHCP Server</header>

<h3>Introduction</h3>
<p>The PyDHCP module lets you manage the pydhcpd daemon from Webmin.
It provides service control, a live view of active DHCP leases, and a built-in editor for the daemon configuration file.</p>

<h3>Service Control</h3>
<p><b>Start / Stop / Restart:</b> Control the pydhcpd systemd service.</p>
<p><b>Reload:</b> Sends SIGHUP to pydhcpd, reloading the configuration without dropping active leases.</p>

<h3>Active Leases</h3>
<p>Shows all entries currently in <code>/etc/pydhcp/core/pydhcpd.leases</code>: IP address, MAC address, hostname (if reported by the client), expiry time, and binding state.</p>

<h3>Configuration</h3>
<p>Opens <code>/etc/pydhcp/core/pydhcpd.conf</code> for editing directly in the browser. After saving, click Reload to apply changes without restarting the daemon.</p>

<footer>
EOF

    cat > "$module_dir/help/intro.es.html" <<'EOF'
<header>Servidor PyDHCP</header>

<h3>Introduccion</h3>
<p>El modulo PyDHCP permite administrar el demonio pydhcpd desde Webmin.
Ofrece control del servicio, una vista en tiempo real de las concesiones DHCP activas y un editor integrado para el archivo de configuracion del demonio.</p>

<h3>Control del Servicio</h3>
<p><b>Iniciar / Detener / Reiniciar:</b> Controla el servicio systemd pydhcpd.</p>
<p><b>Recargar:</b> Envia SIGHUP a pydhcpd, recargando la configuracion sin interrumpir las concesiones activas.</p>

<h3>Concesiones Activas</h3>
<p>Muestra todas las entradas actuales en <code>/etc/pydhcp/core/pydhcpd.leases</code>: direccion IP, direccion MAC, nombre de host (si lo reporta el cliente), hora de expiracion y estado de la concesion.</p>

<h3>Configuracion</h3>
<p>Abre <code>/etc/pydhcp/core/pydhcpd.conf</code> para edicion directamente en el navegador. Despues de guardar, haga clic en Recargar para aplicar los cambios sin reiniciar el demonio.</p>

<footer>
EOF

    cat > "$module_dir/CHANGELOG" <<'EOF'
Version 1.0 (2025)
- Initial release
- Service control: start, stop, restart, reload (SIGHUP)
- Active leases table from /etc/pydhcp/core/pydhcpd.leases
- Built-in editor for /etc/pydhcp/core/pydhcpd.conf
- Multi-language support (English and Spanish)
- Detects pydhcpd installation status
EOF

    if ! base64 -d > "$module_dir/images/icon.gif" <<'ICONEOF'
R0lGODlhMAAwAIUAAP///+Xf7tzU6djP5s7D4KmVyKaRxqOOxB6MPJqDv5eAvZR8ux+LPSiFSCuC
TCGCPzB+UzN8VyN8QX1grHhZqHVVp3JRpXBQpG9Oo15bjWNXkyV1Q2hUmmdUmWhTmm5OompKnGlK
mmdIl2RGk2FFkDg0V0YyaUMvZUAuYUAtYT8uYDouWTotWTsqWjsqWToqWjoqWTspWTopWjopWf//
/wAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACH5BAEAADQALAAAAAAwADAAQAj/AGkI
HEiwoMGDCBMibNECg0MGCCIi8OAQA4CLGDNqxDihIooWChlWHEmypMmTGD4qpAGDYQoUMGPKnEmz
5scWL1YOZKiTBk+dPxMylEgUQQmQAocWjXh0Z4ulTJEanNECBYkPKLNmHXGixYyQDbWKzapSaFgM
ECQ2GDlgo1uMAS54lNoTKN26CF8w3Mu3hYyBevvy/SswsGCGhAm2ZFGiseMVLVwMXOz4ceTJLRhX
LgFZcsIZMQ6LHi24pV2sGDpEYABBw8gLCxLInk2btgILI1XcLSjSoQYHCBpkGFnhQIHjyJMnN0Bh
ZNmFpKNL5wu2YgSJDkYSePtWgPPdiluM/xjJYaz5EEHxglWPd7r7vurTm+0p36DSpU2TPoWa3+d+
/LvdV1R/AhJF4H8Dgsfeggw26OBAMrwn4V4wrBQaCeZlWJEI9RHUGwbXRZRdRdtxt5F3c1XnUFoR
rVVRWyZqFFeKZpFUnoZaPXfQhDzuBRYIQAYp5JBEFkmkbiqmtlprr8VW25Oy3fZdkhBJRJFDMbrV
kUM62nfWb8ENV1FxypWJHHNTmnWCCDiOFYIJHRZEVY/TPQidndDRSVp8CvLWp4d/eklfoPoBZRhf
FXp4KIW8LcpQogXptcFSErAglaSUWgpYC5MWVWmACBooVYESHQiVUaCeaip/o4ZaKqgSLB/1AGRO
xVrUrK3aShSuB0V4mGcQigasQL4KNiyeeAYEADs=
ICONEOF
    then
        rm -f "$module_dir/images/icon.gif"
        warn "cannot write module icon -alert"
    fi

    chown -R root:root "$module_dir" "$module_conf_dir"
    chmod -R 755 "$module_dir"
    chmod 644 "$module_dir"/module.info* "$module_dir/lang/"* "$module_dir/help/"* "$module_dir/CHANGELOG" 2>/dev/null || true
    chmod 755 "$module_dir"/*.cgi 2>/dev/null || true
    chmod 644 "$module_dir/images/"* 2>/dev/null || true

    if [ -f /etc/webmin/webmin.acl ]; then
        for webmin_account in root "$local_user"; do
            [ -z "$webmin_account" ] && continue
            if ! grep -qE "^${webmin_account}:" /etc/webmin/webmin.acl; then
                info "no ${webmin_account} entry in webmin.acl -skip"
                continue
            fi
            grep -qE "^${webmin_account}:.*\b${module_name}\b" /etc/webmin/webmin.acl && continue
            sed -i "s/\(^${webmin_account}:.*\)/\1 ${module_name}/" /etc/webmin/webmin.acl
            info "added module to webmin.acl for ${webmin_account}"
        done
        unset webmin_account
    else
        warn "webmin.acl not found -alert"
    fi

    rm -f /var/webmin/module.infos.cache

    if ! { systemctl restart webmin.service 2>/dev/null || /etc/webmin/restart 2>/dev/null; }; then
        warn "Webmin restart failed, reload it -alert"
    fi

    info "module installed in $module_dir"
    info "module config in $module_conf_dir"
    webmin_port=$(awk -F= '$1 == "port" {print $2; exit}' /etc/webmin/miniserv.conf 2>/dev/null) || webmin_port=""
    if [[ "$webmin_port" =~ $UH_UINT ]] && (( ${#webmin_port} <= 5 && webmin_port >= 1 && webmin_port <= 65535 )); then
        info "module URL https://localhost:${webmin_port}/pydhcp/"
    else
        info "module path /pydhcp/"
    fi
    unset webmin_port
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

uninstall_module() {
    require_webmin || return 1
    if [ ! -d "$module_dir" ]; then
        info "PyDHCP Webmin module is not installed"
        return 0
    fi

    if ! rm -rf "$module_dir" "$module_conf_dir"; then
        err "cannot remove module directories -abort"
        return 1
    fi

    if [ -f /etc/webmin/webmin.acl ]; then
        if ! sed -i "s/[[:space:]]\+${module_name}\b//g" /etc/webmin/webmin.acl; then
            err "cannot edit webmin.acl -abort"
            return 1
        fi
    else
        warn "webmin.acl not found -alert"
    fi

    if ! rm -f /var/webmin/module.infos.cache; then
        err "cannot clear module cache -abort"
        return 1
    fi

    if ! { systemctl restart webmin.service 2>/dev/null || /etc/webmin/restart 2>/dev/null; }; then
        warn "Webmin restart failed, reload it -alert"
    fi

    info "PyDHCP Webmin module uninstalled"
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

show_menu() {
    echo ""
    echo "==== PyDHCP Webmin Installation Menu ===="
    echo "1) Install module"
    echo "2) Uninstall module"
    echo "3) Exit"
    echo -n "Select an option [1-3] [3]: "
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

main() {
    if [ $# -gt 0 ]; then
        case "$1" in
            --install)
                install_module
                return
                ;;
            --uninstall)
                uninstall_module
                return
                ;;
            *)
                err "invalid option -abort"
                echo ""
                show_usage
                exit 1
                ;;
        esac
    fi

    while true; do
        show_menu
        read -r menu_option \
            || abort "cannot read menu option -abort"
        echo ""
        menu_option="${menu_option//[[:space:]]/}"
        [[ -z "$menu_option" ]] && menu_option="3"
        case $menu_option in
            1)
                install_module
                break
                ;;
            2)
                uninstall_module
                break
                ;;
            3)
                break
                ;;
            *)
                info "invalid option -retry"
                sleep 2
                ;;
        esac
    done
}

main "$@"

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: pywebmin done"
