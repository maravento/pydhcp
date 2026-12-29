#!/bin/bash
# maravento.com
#
################################################################################
#
# pydnswebmin -- DNS lists module installer for Webmin
# FILE: tools/pydnswebmin.sh
#
# USAGE:
# COMMAND                               ACTION
# sudo bash pydnswebmin.sh              Interactive menu
# sudo bash pydnswebmin.sh --install    Install the module
# sudo bash pydnswebmin.sh --uninstall  Uninstall the module
# sudo bash pydnswebmin.sh -h           Show this help
# sudo bash pydnswebmin.sh --help       Show this help
#
# Webmin is required by the module.
# --install offers to install Webmin when it is missing.
#
# LOG: pydnswebmin.log, in the directory containing this script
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
    echo "  --install    Install DNS lists Webmin module"
    echo "  --uninstall  Uninstall DNS lists Webmin module"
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
log_file="${script_dir}/pydnswebmin.log"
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
log "INFO: pydnswebmin start..."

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

module_name="pydns"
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
        log "INFO: DNS lists require Webmin, not installed"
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
desc=DNS Lists
longdesc=Unbound blocklist and allowlist of PyDHCP, and their activity
category=servers
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$module_dir/module.info.es" <<'EOF'
desc=Listas DNS
longdesc=Listas negra y blanca de Unbound en PyDHCP, y su actividad
category=servers
os_support=*-linux
version=1.0
depends=webmin
EOF

    cat > "$module_dir/lang/en" <<'EOF'
index_title=DNS Lists
index_status=Status
status_active=Active
status_inactive=Inactive
list_block=Blocklist
list_allow=Allowlist
list_missing=A list file is missing. Run pysetup.sh --update to create it.
log_disabled=Activity is not recorded: add "log-local-actions: yes" to the blocklist.
btn_edit=Edit lists
btn_reload=Reload
btn_refresh=Refresh
btn_save=Save and apply
reload_ok=Unbound reloaded.
reload_error=Unbound was not reloaded:
request_rejected=Request rejected. Reload the page and try again.
total_blocked=Blocked queries
total_allowed=Allowed queries
action_blocked=Blocked
action_allowed=Allowed
entry_removed=Removed
btn_all_on=Show all queries
btn_all_off=Stop showing all
all_notice=Unbound is recording every DNS query. Turn it off when you finish: the log grows quickly.
all_error=Cannot change the query log:
all_title=All queries, latest 100
all_empty=No queries yet. Press Refresh.
table_result=Result
result_answered=Answered
result_missing=Not found
result_failed=Failed
top_title=Activity by domain, last 24 hours
recent_title=Latest 100 queries
no_activity=No query matched the lists in the last 24 hours.
table_entry=List entry
table_action=Action
table_hits=Queries
table_clients=Clients
table_last=Last query
table_time=Time
table_client=Client
table_name=Requested domain
table_record=Record
lists_title=Edit DNS Lists
help_block=Blocks each domain and its subdomains. One line per domain: <code>local-zone: "example.com" always_nxdomain</code>
help_allow=Subdomains of a blocked domain that must work. One line per domain: <code>local-zone: "mail.example.com" always_transparent</code>
too_big=The list is larger than 1 MB. Edit the file on the server.
save_ok=List saved and applied.
save_error=Cannot save the list
line_error=Not saved. This line does not belong in the list:
syntax_error=Not saved. Unbound rejects the list:
full_error=Not saved. The previous list was restored. Unbound rejects its configuration:
restore_error=The previous list could not be restored. Do not restart Unbound. Error:
EOF

    cat > "$module_dir/lang/es" <<'EOF'
index_title=Listas DNS
index_status=Estado
status_active=Activo
status_inactive=Inactivo
list_block=Lista negra
list_allow=Lista blanca
list_missing=Falta un archivo de lista. Ejecute pysetup.sh --update para crearlo.
log_disabled=La actividad no se registra: agregue "log-local-actions: yes" a la lista negra.
btn_edit=Editar listas
btn_reload=Recargar
btn_refresh=Actualizar
btn_save=Guardar y aplicar
reload_ok=Unbound recargado.
reload_error=No se recargo Unbound:
request_rejected=Solicitud rechazada. Recargue la pagina e intente de nuevo.
total_blocked=Consultas bloqueadas
total_allowed=Consultas permitidas
action_blocked=Bloqueado
action_allowed=Permitido
entry_removed=Quitado
btn_all_on=Ver todas las consultas
btn_all_off=Dejar de ver todas
all_notice=Unbound registra todas las consultas DNS. Apaguelo al terminar: el registro crece rapido.
all_error=No se puede cambiar el registro de consultas:
all_title=Todas las consultas, ultimas 100
all_empty=Aun no hay consultas. Pulse Actualizar.
table_result=Resultado
result_answered=Respondida
result_missing=No existe
result_failed=Fallida
top_title=Actividad por dominio, ultimas 24 horas
recent_title=Ultimas 100 consultas
no_activity=Ninguna consulta coincidio con las listas en las ultimas 24 horas.
table_entry=Entrada de la lista
table_action=Accion
table_hits=Consultas
table_clients=Equipos
table_last=Ultima consulta
table_time=Hora
table_client=Equipo
table_name=Dominio pedido
table_record=Registro
lists_title=Editar listas DNS
help_block=Bloquea cada dominio y sus subdominios. Una linea por dominio: <code>local-zone: "example.com" always_nxdomain</code>
help_allow=Subdominios de un dominio bloqueado que deben funcionar. Una linea por dominio: <code>local-zone: "mail.example.com" always_transparent</code>
too_big=La lista supera 1 MB. Edite el archivo en el servidor.
save_ok=Lista guardada y aplicada.
save_error=No se puede guardar la lista
line_error=No guardado. Esta linea no corresponde a la lista:
syntax_error=No guardado. Unbound rechaza la lista:
full_error=No guardado. Se restauro la lista anterior. Unbound rechaza su configuracion:
restore_error=No se pudo restaurar la lista anterior. No reinicie Unbound. Error:
EOF

    cat > "$module_dir/pydns-lib.pl" <<'LIBPL'
# PyDHCP DNS lists Webmin module — shared functions
# FILE: pydns/pydns-lib.pl
use strict;
use warnings;

our %LISTS = (
    block => { file => '/etc/unbound/unbound.conf.d/blockdns.conf', type => 'always_nxdomain' },
    allow => { file => '/etc/unbound/unbound.conf.d/allowdns.conf', type => 'always_transparent' },
);
our $CHECKCONF = '/usr/sbin/unbound-checkconf';
our $CONTROL = '/usr/sbin/unbound-control';

# Per-install CSRF secret, stored 0600 and required back on every change.
sub csrf_token {
    our $module_config_directory;
    my $f = "$module_config_directory/.csrf_token";
    my $tok = '';
    if (open(my $fh, '<', $f)) { local $/; $tok = <$fh> // ''; close($fh); $tok =~ s/\s+//g; }
    return $tok if $tok =~ /^[0-9a-f]{64}$/;
    my $buf = '';
    if (open(my $r, '<', '/dev/urandom')) { binmode $r; read($r, $buf, 32); close($r); }
    die "cannot read /dev/urandom" if length($buf) != 32;
    $tok = unpack('H*', $buf);
    my $old_umask = umask(0177);
    open(my $fh, '>', $f) or die "cannot write the CSRF token: $!";
    print $fh $tok;
    close($fh);
    umask($old_umask);
    return $tok;
}

# Run a command and return its exit status and its output. The arguments are
# passed as a list: the shell only joins the error output.
sub run_command {
    my @cmd = @_;
    open(my $fh, '-|', '/bin/sh', '-c', 'exec "$@" 2>&1', 'sh', @cmd) or return (127, "$!");
    my $output = do { local $/; <$fh> } // '';
    close($fh);
    return ($? ? ($? >> 8 || 1) : 0, $output);
}

# Unbound stops if it reloads a broken configuration: always check it first.
sub reload_unbound {
    my ($status, $output) = &run_command($CHECKCONF);
    return ($status, $output) if $status;
    my ($reload_status, $reload_output) = &run_command('systemctl', 'reload', 'unbound');
    return ($reload_status, $output . $reload_output);
}

sub read_list {
    my ($file) = @_;
    open(my $fh, '<', $file) or return undef;
    my $content = do { local $/; <$fh> } // '';
    close($fh);
    return $content;
}

sub count_domains {
    my ($content) = @_;
    my $count = () = ($content // '') =~ /^\s*local-zone:/mg;
    return $count;
}

# Domain name in lowercase, without the final dot
sub plain_domain {
    my ($name) = @_;
    $name =~ s/\.$//;
    return lc($name);
}

# Domains that a list contains now
sub list_domains {
    my ($content) = @_;
    return map { &plain_domain($_) => 1 }
        ($content // '') =~ /^\s*local-zone:\s*"?([^"\s]+)/mg;
}

# Returns the first line that does not belong in a list, or 0
sub invalid_line {
    my ($content, $type) = @_;
    my $label = qr/[A-Za-z0-9_](?:[A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?/;
    my $number = 0;
    for my $line (split(/\n/, $content)) {
        $number++;
        next if $line =~ /^\s*(?:#.*)?$/;
        next if $line =~ /^\s*server:\s*(?:#.*)?$/;
        next if $line =~ /^\s*log-local-actions:\s*(?:yes|no)\s*(?:#.*)?$/;
        next if $line =~ /^\s*local-zone:\s*("?)($label(?:\.$label)*\.?)\1\s+$type\s*(?:#.*)?$/
            && length($2) <= 253;
        return $number;
    }
    return 0;
}

sub page_style {
    print <<'EOCSS';
<style>
.pdn-section { margin:20px 0; background:#fff; color:#212529; border:1px solid #dee2e6; border-radius:6px; overflow:hidden; }
.pdn-title { background:#3b2a5a; padding:10px 16px; font-weight:600; font-size:14px; color:#fff; }
.pdn-bar { display:flex; align-items:center; gap:20px; padding:14px 16px; flex-wrap:wrap; }
.pdn-badge { display:inline-block; white-space:nowrap; padding:4px 14px; border-radius:12px; font-size:13px; font-weight:600; }
.pdn-ok { background:#d4edda; color:#155724; border:1px solid #c3e6cb; }
.pdn-bad { background:#f8d7da; color:#721c24; border:1px solid #f5c6cb; }
.pdn-warn { background:#fff3cd; color:#856404; border:1px solid #ffeeba; }
.pdn-old { background:#e2e3e5; color:#383d41; border:1px solid #d6d8db; }
.pdn-msg { margin:10px 0; padding:10px 14px; border-radius:4px; font-size:13px; white-space:pre-wrap; }
.pdn-btn { display:inline-block; box-sizing:border-box; padding:6px 18px; border:1px solid; border-radius:4px; cursor:pointer; font-family:inherit; font-size:13px; line-height:18px; color:#fff !important; text-decoration:none; }
.pdn-btn-edit { background:#1f5fbf; border-color:#1f5fbf; }
.pdn-btn-edit:hover { background:#174a96; }
.pdn-btn-reload { background:#b45309; border-color:#b45309; }
.pdn-btn-reload:hover { background:#8a3f06; }
.pdn-btn-refresh { background:#86308f; border-color:#86308f; }
.pdn-btn-refresh:hover { background:#67246e; }
.pdn-btn-on { background:#0f766e; border-color:#0f766e; }
.pdn-btn-on:hover { background:#0b5750; }
.pdn-btn-off { background:#a71d2a; border-color:#a71d2a; }
.pdn-btn-off:hover { background:#8f1a24; }
.pdn-table { width:100%; border-collapse:collapse; }
.pdn-table th { background:#ced4da; padding:10px 14px; text-align:left; font-size:13px; }
.pdn-table td { padding:9px 14px; border-bottom:1px solid #f1f3f5; font-size:13px; word-break:break-all; }
.pdn-empty { padding:20px 16px; color:#6c757d; font-size:13px; }
.pdn-text { width:100%; height:320px; box-sizing:border-box; font-family:monospace; font-size:13px; padding:10px; border:1px solid #ced4da; }
</style>
EOCSS
}

sub message_box {
    my ($class, $text) = @_;
    return "<div class='pdn-msg $class'>$text</div>\n";
}

1;
LIBPL

    cat > "$module_dir/index.cgi" <<'INDEXCGI'
#!/usr/bin/perl
# PyDHCP DNS lists Webmin module — activity page
# FILE: pydns/index.cgi
use strict;
use warnings;
use POSIX qw(strftime);

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();
&ReadParse();

our ($module_name, %text, %in, %LISTS, $CONTROL);
&load_language($module_name);
do './pydns-lib.pl' or die "cannot load pydns-lib.pl";

my $RECENT_MAX = 100;
my $TOP_MAX = 50;
my $CSRF = &csrf_token();
my $message = '';

if (($in{'action'} || '') eq 'reload') {
    if (($ENV{'REQUEST_METHOD'} || '') ne 'POST' || ($in{'token'} || '') ne $CSRF) {
        $message = &message_box('pdn-bad', $text{'request_rejected'});
    } else {
        my ($status, $output) = &reload_unbound();
        $message = $status
            ? &message_box('pdn-bad', "$text{'reload_error'}\n" . &html_escape($output))
            : &message_box('pdn-ok', $text{'reload_ok'});
    }
} elsif (($in{'action'} || '') =~ /^all_(on|off)$/) {
    my $value = $1 eq 'on' ? 'yes' : 'no';
    if (($ENV{'REQUEST_METHOD'} || '') ne 'POST' || ($in{'token'} || '') ne $CSRF) {
        $message = &message_box('pdn-bad', $text{'request_rejected'});
    } else {
        my ($status, $output) = &run_command($CONTROL, 'set_option', 'log-replies:', $value);
        $message = &message_box('pdn-bad', "$text{'all_error'}\n" . &html_escape($output)) if $status;
    }
}

print "Cache-Control: no-cache, no-store, must-revalidate\r\n";
&ui_print_header(undef, $text{'index_title'}, "", undef, 0, 1);
&page_style();
print $message;

my (undef, $state) = &run_command('systemctl', 'is-active', 'unbound');
my $active = $state =~ /^active\s*$/;
# Every query is recorded only while this option is on. A reload turns it off.
my ($all_status, $all_value) = &run_command($CONTROL, 'get_option', 'log-replies');
my $all_on = !$all_status && $all_value =~ /^yes\s*$/;
my $block_content = &read_list($LISTS{block}{file});
my $allow_content = &read_list($LISTS{allow}{file});

print "<div class='pdn-section'><div class='pdn-title'>$text{'index_status'}</div><div class='pdn-bar'>\n";
print "<span class='pdn-badge ", ($active ? 'pdn-ok' : 'pdn-bad'), "'>Unbound: ",
    ($active ? $text{'status_active'} : $text{'status_inactive'}), "</span>\n";
print "<span>$text{'list_block'}: <b>", &count_domains($block_content), "</b></span>\n";
print "<span>$text{'list_allow'}: <b>", &count_domains($allow_content), "</b></span>\n";
print "<a class='pdn-btn pdn-btn-edit' href='lists.cgi'>$text{'btn_edit'}</a>\n";
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='reload'><button type='submit' class='pdn-btn pdn-btn-reload'>$text{'btn_reload'}</button></form>\n";
print "<a class='pdn-btn pdn-btn-refresh' href='index.cgi'>$text{'btn_refresh'}</a>\n";
my $all_next = $all_on ? 'off' : 'on';
print "<form method='post' action='index.cgi' style='display:inline'><input type='hidden' name='token' value='$CSRF'><input type='hidden' name='action' value='all_$all_next'><button type='submit' class='pdn-btn pdn-btn-$all_next'>", $text{"btn_all_$all_next"}, "</button></form>\n";
print "</div></div>\n";
print &message_box('pdn-warn', $text{'all_notice'}) if $all_on;

if (!defined $block_content || !defined $allow_content) {
    print &message_box('pdn-warn', $text{'list_missing'});
}
if (defined $block_content && $block_content !~ /^\s*log-local-actions:\s*yes\b/m) {
    print &message_box('pdn-warn', $text{'log_disabled'});
}

# Queries that matched a list, as Unbound writes them:
# info: <list entry> <type> <client>@<port> <queried name> <record> IN
my (@recent, %top);
my %total = (nxdomain => 0, transparent => 0);
if (open(my $journal, '-|', 'journalctl', '-q', '--no-pager', '-u', 'unbound',
        '--since', '24 hours ago', '-o', 'short-unix',
        '-g', ' always_(nxdomain|transparent) ')) {
    while (my $line = <$journal>) {
        my ($when, $zone, $action, $client, $name, $record) = $line =~
            /^(\d+)\.\d+ \S+ [^:]+: \[[0-9:a-f]+\] info: (\S+) always_(nxdomain|transparent) ([0-9A-Fa-f:.]+)\@\d+ (\S+) (\S+) IN\s*$/
            or next;
        $total{$action}++;
        my $entry = $top{"$zone $action"} ||= { zone => $zone, action => $action, hits => 0, clients => {} };
        $entry->{hits}++;
        $entry->{clients}{$client} = 1;
        $entry->{last} = $when;
        push @recent, [$when, $client, $name, $record, $zone, $action];
        shift @recent if @recent > $RECENT_MAX;
    }
    close($journal);
}

my %listed = (
    nxdomain => { &list_domains($block_content) },
    transparent => { &list_domains($allow_content) },
);

sub action_label {
    my ($action, $zone) = @_;
    return "<span class='pdn-badge pdn-old'>$text{'entry_removed'}</span>"
        if !$listed{$action}{&plain_domain($zone)};
    return $action eq 'nxdomain'
        ? "<span class='pdn-badge pdn-bad'>$text{'action_blocked'}</span>"
        : "<span class='pdn-badge pdn-ok'>$text{'action_allowed'}</span>";
}

sub show_name {
    my ($name) = @_;
    $name =~ s/\.$//;
    return &html_escape($name);
}

# Replies, as Unbound writes them after the line of the list that matched:
# info: <client> <queried name> <record> IN <result> <seconds> <cached> <size>
if ($all_on) {
    my (@all, %matched);
    if (open(my $journal, '-|', 'journalctl', '-q', '--no-pager', '-u', 'unbound',
            '-n', 3 * $RECENT_MAX, '-o', 'short-unix')) {
        while (my $line = <$journal>) {
            my ($when, $thread, $info) = $line =~ /^(\d+)\.\d+ \S+ [^:]+: \[([0-9:a-f]+)\] info: (.*\S)\s*$/ or next;
            if ($info =~ /^(\S+) always_nxdomain ([0-9A-Fa-f:.]+)\@\d+ (\S+ \S+) IN$/) {
                $matched{"$thread $2 $3"} = $1;
            } elsif ($info =~ /^([0-9A-Fa-f:.]+) (\S+) (\S+) IN ([A-Z]+) [0-9.]+ [01] \d+$/) {
                push @all, [$when, $1, $2, $3, $4, delete $matched{"$thread $1 $2 $3"}];
                shift @all if @all > $RECENT_MAX;
            }
        }
        close($journal);
    }
    print "<div class='pdn-section'><div class='pdn-title'>$text{'all_title'}</div>\n";
    if (@all) {
        print "<table class='pdn-table'><tr><th>$text{'table_time'}</th><th>$text{'table_client'}</th><th>$text{'table_name'}</th><th>$text{'table_record'}</th><th>$text{'table_result'}</th></tr>\n";
        for my $row (reverse @all) {
            my ($when, $client, $name, $record, $result, $zone) = @$row;
            my $label = defined $zone ? &action_label('nxdomain', $zone)
                : $result eq 'NOERROR' ? "<span class='pdn-badge pdn-ok'>$text{'result_answered'}</span>"
                : $result eq 'NXDOMAIN' ? "<span class='pdn-badge pdn-old'>$text{'result_missing'}</span>"
                : "<span class='pdn-badge pdn-warn'>$text{'result_failed'}</span>";
            print "<tr><td>", strftime('%Y-%m-%d %H:%M:%S', localtime($when)), "</td><td>", &html_escape($client),
                "</td><td>", &show_name($name), "</td><td>", &html_escape($record), "</td><td>$label</td></tr>\n";
        }
        print "</table>\n";
    } else {
        print "<div class='pdn-empty'>$text{'all_empty'}</div>\n";
    }
    print "</div>\n";
}

print "<div class='pdn-section'><div class='pdn-title'>$text{'top_title'}</div>\n";
print "<div class='pdn-bar'><span>$text{'total_blocked'}: <b>$total{nxdomain}</b></span><span>$text{'total_allowed'}: <b>$total{transparent}</b></span></div>\n";
my @top = sort { $b->{hits} <=> $a->{hits} || $a->{zone} cmp $b->{zone} } values %top;
if (@top) {
    print "<table class='pdn-table'><tr><th>$text{'table_entry'}</th><th>$text{'table_action'}</th><th>$text{'table_hits'}</th><th>$text{'table_clients'}</th><th>$text{'table_last'}</th></tr>\n";
    for my $entry (@top[0 .. (@top > $TOP_MAX ? $TOP_MAX : @top) - 1]) {
        print "<tr><td>", &show_name($entry->{zone}), "</td><td>", &action_label($entry->{action}, $entry->{zone}),
            "</td><td>$entry->{hits}</td><td>", scalar(keys %{$entry->{clients}}),
            "</td><td>", strftime('%Y-%m-%d %H:%M:%S', localtime($entry->{last})), "</td></tr>\n";
    }
    print "</table>\n";
} else {
    print "<div class='pdn-empty'>$text{'no_activity'}</div>\n";
}
print "</div>\n";

if (@recent) {
    print "<div class='pdn-section'><div class='pdn-title'>$text{'recent_title'}</div>\n";
    print "<table class='pdn-table'><tr><th>$text{'table_time'}</th><th>$text{'table_client'}</th><th>$text{'table_name'}</th><th>$text{'table_record'}</th><th>$text{'table_entry'}</th><th>$text{'table_action'}</th></tr>\n";
    for my $row (reverse @recent) {
        my ($when, $client, $name, $record, $zone, $action) = @$row;
        print "<tr><td>", strftime('%Y-%m-%d %H:%M:%S', localtime($when)), "</td><td>", &html_escape($client),
            "</td><td>", &show_name($name), "</td><td>", &html_escape($record),
            "</td><td>", &show_name($zone), "</td><td>", &action_label($action, $zone), "</td></tr>\n";
    }
    print "</table></div>\n";
}

&ui_print_footer();
INDEXCGI

    cat > "$module_dir/lists.cgi" <<'LISTSCGI'
#!/usr/bin/perl
# PyDHCP DNS lists Webmin module — list editor
# FILE: pydns/lists.cgi
use strict;
use warnings;
use File::Copy;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL O_NOFOLLOW);

do '../web-lib.pl';
do '../ui-lib.pl';
&init_config();
&ReadParse();

our ($module_name, %text, %in, %LISTS, $CHECKCONF);
&load_language($module_name);
do './pydns-lib.pl' or die "cannot load pydns-lib.pl";

# Lists above this size are edited on the server
my $EDIT_MAX = 1024 * 1024;
my $CSRF = &csrf_token();
my $message = '';
my %draft;

# Replace one list. Returns an error text, or '' when it was saved and applied.
sub save_list {
    my ($list, $content) = @_;
    my $file = $list->{file};
    my $tmp = "$file.tmp";
    my $backup = "$file.webmin.bak";

    my $line = &invalid_line($content, $list->{type});
    return "$text{'line_error'} $line" if $line;
    return "$text{'save_error'}: symlink" if -l $file || -l $backup;

    unlink($tmp);
    sysopen(my $fh, $tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600)
        or return "$text{'save_error'}: $!";
    my $written = print $fh $content;
    $written = close($fh) && $written;
    if (!$written || !chmod(0644, $tmp)) {
        unlink($tmp);
        return "$text{'save_error'}: $!";
    }
    my ($status, $output) = &run_command($CHECKCONF, $tmp);
    if ($status) {
        unlink($tmp);
        return "$text{'syntax_error'}\n" . &html_escape($output);
    }
    my $existed = -f $file;
    if ($existed && !copy($file, $backup)) {
        unlink($tmp);
        return "$text{'save_error'}: $!";
    }
    chmod(0644, $backup) if $existed;
    if (!rename($tmp, $file)) {
        unlink($tmp);
        return "$text{'save_error'}: $!";
    }
    ($status, $output) = &run_command($CHECKCONF);
    if ($status) {
        my $restored = $existed ? copy($backup, $file) : unlink($file);
        return ($restored ? $text{'full_error'} : $text{'restore_error'}) . "\n" . &html_escape($output);
    }
    ($status, $output) = &reload_unbound();
    return "$text{'reload_error'}\n" . &html_escape($output) if $status;
    return '';
}

if (($in{'action'} || '') eq 'save') {
    my $key = $in{'list'} || '';
    if (($ENV{'REQUEST_METHOD'} || '') ne 'POST' || ($in{'token'} || '') ne $CSRF
        || !exists $LISTS{$key} || !defined $in{'content'}) {
        $message = &message_box('pdn-bad', $text{'request_rejected'});
    } else {
        my $content = $in{'content'};
        $content =~ s/\r\n?/\n/g;
        $content .= "\n" if $content ne '' && $content !~ /\n\z/;
        my $error = &save_list($LISTS{$key}, $content);
        if ($error ne '') {
            $draft{$key} = $content;
            $message = &message_box('pdn-bad', $error);
        } else {
            $message = &message_box('pdn-ok', $text{'save_ok'});
        }
    }
}

print "Cache-Control: no-cache, no-store, must-revalidate\r\n";
&ui_print_header(undef, $text{'lists_title'}, "", undef, 0, 1);
&page_style();
print $message;

for my $key ('block', 'allow') {
    my $list = $LISTS{$key};
    print "<div class='pdn-section'><div class='pdn-title'>", $text{"list_$key"}, " &mdash; ", &html_escape($list->{file}), "</div>\n";
    print "<div style='padding:14px 16px'><p>", $text{"help_$key"}, "</p>\n";
    if ((-s $list->{file} || 0) > $EDIT_MAX) {
        print &message_box('pdn-warn', $text{'too_big'}), "</div></div>\n";
        next;
    }
    my $content = &html_escape($draft{$key} // &read_list($list->{file}) // "server:\n");
    print "<form method='post' action='lists.cgi'><input type='hidden' name='token' value='$CSRF'>";
    print "<input type='hidden' name='action' value='save'><input type='hidden' name='list' value='$key'>\n";
    print "<textarea class='pdn-text' name='content' spellcheck='false'>\n$content</textarea><br><br>\n";
    print "<button type='submit' class='pdn-btn pdn-btn-edit'>$text{'btn_save'}</button></form></div></div>\n";
}

&ui_print_footer("index.cgi", $text{'index_title'});
LISTSCGI

    cat > "$module_dir/help/intro.en.html" <<'EOF'
<header>DNS Lists</header>
<p>Shows the queries that matched the Unbound blocklist or allowlist in the last 24 hours, with the client that made them. It also edits both lists.</p>
<p>Queries that match no list are not shown.</p>
<footer>
EOF

    cat > "$module_dir/help/intro.es.html" <<'EOF'
<header>Listas DNS</header>
<p>Muestra las consultas que coincidieron con la lista negra o la lista blanca de Unbound en las ultimas 24 horas, y el equipo que las hizo. Tambien permite editar ambas listas.</p>
<p>Las consultas que no coinciden con ninguna lista no se muestran.</p>
<footer>
EOF

    if ! base64 -d > "$module_dir/images/icon.gif" <<'ICONEOF'
R0lGODlhMAAwAIUAAP////38/ff6/fn09ev0+/vs7frp6uLs9d7r99jq+N7j7c7j9vjd3ubU28bg
9bnY8rDR7qfF4eqZnpfG7ou/63y36Wer5Vmk40qb4EKX30KR1TeR3S2M3OaEiuBpcGWArS2F0S1r
qimE0ymD0ieBzyV8ySZzuyByvR1ttxxnrhdfpxZdoxVcoxZbohRboRRaoRRaoBRanxNaoNpLU9g/
R9Y5QtUwOdMqM9MmMNIjLRRZoBNZoBNZn////wAAAAAAACH5BAEAAD0ALAAAAAAwADAAQAj/AHsI
HEiwoMGDCBMi3AFjhQgOECM6AGABIgAAGThcAJAgYkQRKmDwUDgQBgqPKCdWjHgxI0QMABCg9HgC
hg6EMGCUmBkRAQAMHltG3HARwAAJHmjkyFHDg4QCFyMohMFixEyYHS3GBOBhqdevYMPOAKCAZEEd
OmLkzLkAQIewcMF6AHCApAwYL1CQgHiBQFEAAlaSQOHCptmDOl6M+Mu4sePHGljAmArjseXLlkNM
XmiSJwcLAB4ExbgxwIy4cWkMAKCQR04UD18KAEDhbw2vDDADMHBjKY4ArA+bVWC0A464ODxArStc
oAwda6NLl7GjOcmcLU6kBDCBQ8sKHFGW/5Bc3fpd7TMncGeJESJ4CDxLwCivEPpenrW7s3fJIb9n
EYYhpJZVnvnFn3ftsecZBwBuZhB0GUQo4YQtUQjABRP6dYEFEPhU1AEQfOCgQTCosCAEAFQwWkYb
tGXAaagtRUNuZRX0mm6NDWBDjMgZEFxBDKkQW0SgLaDVRV/hCMBtS/lIkms5pXACCRhMBIBfEvCI
WgcASGXdQREAwMCOWuZwQwOhfSkccUUZYABwFzGnJkFpqWWTa3M2twN0JaJQggYohoZBCSiEBINa
eQIZJYEcZOCXetwBBhREIqCQ00hz5rTCfUSGh2BGE6no0Qgh3WQdDC1wGhFMB+wHUVsXzP8kwgoj
KsRQCkrmCoAJItnV2YQSgueAhRhGiCIFwEbIQU0yTGWiZyiKqhV/oDmwYAq10qnTgj5NOu1QgC1I
QoAkwrAggigJFZGBC7aQrUA56SpvUZohBN2QM7HrKnttWbZAQp15BuuKELUIQAASkBnWDR2sViNB
d6nqkX+uomgAk1rakJuXA8XgggjzApBlmV9x+bBA0IGQbAbqTSDhRQ+ITHJYEnR5Von4vkrRkQAo
tRSamDHQWw44HIxYQzt51BYFCCLplZIYO5kQQyycEJsFs/3V1VI31OD112B7PXQOYyFw2HPRtRBC
CB8AUMDYM+OQW6IEGeUzyTVARXdBxDEhcDdqNaAp594EhbmbBDMcR/QMHeSWJuEkRaAAnDFxbFBA
ADs=
ICONEOF
    then
        rm -f "$module_dir/images/icon.gif"
        warn "cannot write module icon -alert"
    fi

    chown -R root:root "$module_dir" "$module_conf_dir"
    chmod -R 755 "$module_dir"
    chmod 644 "$module_dir"/module.info* "$module_dir/lang/"* "$module_dir/help/"* 2>/dev/null || true
    chmod 644 "$module_dir/pydns-lib.pl"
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
        info "module URL https://localhost:${webmin_port}/pydns/"
    else
        info "module path /pydns/"
    fi
    unset webmin_port
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

uninstall_module() {
    require_webmin || return 1
    if [ ! -d "$module_dir" ]; then
        info "DNS lists Webmin module is not installed"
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

    info "DNS lists Webmin module uninstalled"
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

show_menu() {
    echo ""
    echo "==== DNS Lists Webmin Installation Menu ===="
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

log "INFO: pydnswebmin done"
