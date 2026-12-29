#!/bin/bash
# maravento.com
#
################################################################################
#
# pybk -- configuration backup for pydhcp
# FILE: tools/pybk.sh
#
# USAGE:
# COMMAND                        ACTION
# sudo bash pybk.sh              Create a backup now
# sudo bash pybk.sh --install    Register the @monthly cron entry
# sudo bash pybk.sh --uninstall  Remove the cron entry (keeps archives)
# sudo bash pybk.sh --restore    Restore a backup chosen from the list
#
# LOG: /var/log/pydhcp.log
#
################################################################################

set -euo pipefail

# root check
if [ "$(command -p id -u)" != "0" ]; then
    echo "$(command -p date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# logging
log_file="/var/log/pydhcp.log"
log() {
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# dependencies
for dep_pkg in zip unzip iproute2 coreutils findutils util-linux cron diffutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

pydhcp_env="/etc/pydhcp/pydhcp.env"
installed_path="/etc/pydhcp/tools/$(basename "$0")"
restore_tmp=""

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# CRON_D
# Replace one task; retain other project tasks and serialize writers.
cron_d_set() (
    local match="$1" line="$2"
    local cron_file="/etc/cron.d/pydhcp"
    local cron_tmp cron_status

    [ -n "$match" ] || return 1
    [ ! -L "$cron_file" ] || return 1
    [ ! -e "$cron_file" ] || [ -f "$cron_file" ] || return 1
    [ ! -L "${cron_file}.lock" ] || return 1
    (umask 077; : >> "${cron_file}.lock") || return 1
    exec 201>"${cron_file}.lock" || return 1
    flock -x 201 || return 1
    if [ -e "${cron_file}.update-disabled" ] && [ "${UPDATE_CRON_OWNER:-}" != "$$" ]; then
        return 1
    fi

    cron_tmp=$(mktemp "${cron_file}.XXXXXX") || return 1
    trap 'rm -f -- "$cron_tmp"' EXIT
    if [ -f "$cron_file" ]; then
        grep -vF -- "$match" "$cron_file" > "$cron_tmp" || {
            cron_status=$?
            [ "$cron_status" -eq 1 ] || return 1
        }
    fi
    if [ -n "$line" ]; then
        printf '%s\n' "$line" >> "$cron_tmp" || return 1
    fi
    if [ -s "$cron_tmp" ]; then
        chmod 644 "$cron_tmp" && chown root:root "$cron_tmp" || return 1
        mv -fT -- "$cron_tmp" "$cron_file" || return 1
    else
        rm -f -- "$cron_file" || return 1
    fi
)

# Monthly is the floor, not a recommendation: it exists so an untouched
# system still has a recent copy. Run it by hand before any change.
register_cron() {
    # Deploy self first: the cron entry must point at a path that exists,
    # whether this ran from the repo or from its final location.
    local script_path
    script_path="$(readlink -f "$0")"
    if [ "$script_path" != "$installed_path" ]; then
        if ! mkdir -p "$(dirname "$installed_path")"; then
            log "ERROR: cannot create $(dirname "$installed_path") -abort"
            exit 1
        fi
        install -m 644 -o root -g root "$(dirname "$script_path")/pydhcpenv.sh" "$(dirname "$installed_path")/pydhcpenv.sh" \
            || { log "ERROR: cannot deploy pydhcpenv.sh -abort"; exit 1; }
        cmp -s -- "$(dirname "$script_path")/pydhcpenv.sh" "$(dirname "$installed_path")/pydhcpenv.sh" \
            || { log "ERROR: src and dst do not match: pydhcpenv.sh -abort"; exit 1; }
        install -m 750 -o root -g root "$script_path" "$installed_path" \
            || { log "ERROR: cannot deploy $(basename "$installed_path") -abort"; exit 1; }
        cmp -s -- "$script_path" "$installed_path" \
            || { log "ERROR: src and dst do not match: $(basename "$installed_path") -abort"; exit 1; }
        log "INFO: deployed to $installed_path"
    fi

    cron_d_set "$installed_path" "@monthly root $installed_path" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: pybk backup cron registered, runs @monthly"
}

deregister_cron() {
    cron_d_set "$installed_path" "" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: pybk backup cron removed, archives kept"
}

# Keep only the last 3 backups. --restore calls it at the end, so a failed
# restore never loses the chosen backup.
prune_backups() {
    if [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
        log "ERROR: BACKUP_DIR must be $backup_dir -abort"
        exit 1
    fi
    backup_pattern=".*/pybk_[0-9]{8}_[0-9]{6}[.]zip"
    retention_ok=1
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        \( ! -type f -o ! -regex "$backup_pattern" \) -exec rm -rf -- {} + || retention_ok=0
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        -type f -regex "$backup_pattern" -print0 |
        sort -z | head -z -n -3 | xargs -0 -r rm -f -- || retention_ok=0
    (( retention_ok )) || log "WARNING: backup retention incomplete -alert"
}

do_backup() {
    if ! install -d -m 700 -o root -g root "$backup_dir"; then
        log "ERROR: cannot create BACKUP_DIR from $(basename "$pydhcp_env") -abort"
        exit 1
    fi

    # Project files and relevant system configuration are listed explicitly
    # so the project state can be restored.
    backup_list=()
    for backup_item in \
        /etc/pydhcp \
        "$ACL_PATH"/mac-*.txt \
        /etc/systemd/system/pydhcpd.service \
        /etc/systemd/system/pydhcp-dns.service \
        /etc/systemd/system/pydhcp-dns.path \
        /etc/systemd/system/pydhcp-dns.timer \
        /etc/unbound \
        /etc/default/unbound \
        /var/lib/pydhcp-dns \
        /etc/init.d/pydhcpd \
        /etc/logrotate.d/pydhcp \
        /etc/cron.d/pydhcp \
        /etc/webmin/pydhcp \
        /usr/share/webmin/pydhcp \
        /etc/webmin/pydns \
        /usr/share/webmin/pydns \
        /var/www/wpad \
        /etc/apache2/sites-available/wpad.conf \
        /etc/apache2/sites-enabled/wpad.conf \
        /etc/apache2/ports.conf
    do
        if [ -e "$backup_item" ]; then
            backup_list+=("$backup_item")
        else
            log "INFO: $backup_item not found"
        fi
    done

    if (( ${#backup_list[@]} == 0 )); then
        log "ERROR: cannot find PyDHCP installation paths -abort"
        exit 1
    fi

    # Build under a .part name so zip always starts from nothing, and so a failed
    # run can only ever delete its own work. The archive takes its final name once
    # zip has succeeded, which also keeps the retention glob from seeing a partial.
    while [[ -e "$backup_zip" || -L "$backup_zip" \
          || -e "${backup_zip}.part" || -L "${backup_zip}.part" ]]; do
        sleep 1
        backup_zip="${backup_dir}/pybk_$(date +%Y%m%d_%H%M%S).zip"
    done
    backup_part="${backup_zip}.part"
    trap 'rm -f -- "$backup_part"; log "ERROR: backup interrupted -abort"; exit 130' INT
    if (
        umask 077
        if [[ -t 2 ]] && zip_output=$(mktemp); then
            printf 'Compressing' >&2
            # fd 200 is closed here so the orphan sleep cannot keep the lock after the script exits
            while sleep 1; do printf '.' >&2; done 200>&- &
            progress_pid=$!
            trap '
                kill "$progress_pid" 2>/dev/null || true
                wait "$progress_pid" 2>/dev/null || true
                printf "\n" >&2
                cat -- "$zip_output" >&2
                rm -f -- "$zip_output"
            ' EXIT
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}" >"$zip_output" 2>&1
        else
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}"
        fi
    ); then
        trap - INT
        chmod 600 "$backup_part"
        if ! mv -fT -- "$backup_part" "$backup_zip"; then
            rm -f "$backup_part"
            log "ERROR: cannot rename to $(basename "$backup_zip") -abort"
            exit 1
        fi
        log "INFO: backup written to $(basename "$backup_zip")"
    else
        zip_status=$?
        trap - INT
        rm -f "$backup_part"
        log "ERROR: zip failed ($zip_status): $(basename "$backup_zip") -abort"
        exit 1
    fi
}

# keep_port <apache site> <env file> <env key>
# ports.conf is not restored: use the current port that Apache listens on
keep_port() {
    local site="$1" env_file="$2" env_key="$3" port
    for port in \
        "$(sed -nE 's/^[[:space:]]*<VirtualHost[[:space:]]+[^>]*:([0-9]+)>.*/\1/p' "$site" 2>/dev/null | head -n 1)" \
        "$(sed -n "s/^${env_key}=//p" "$env_file" 2>/dev/null | head -n 1)"; do
        [[ "$port" =~ $UH_UINT ]] || continue
        grep -qE "^[[:space:]]*Listen[[:space:]]+([^[:space:]]+:)?${port}([[:space:]]|$)" \
            /etc/apache2/ports.conf 2>/dev/null || continue
        if [ -f "${stage}${site}" ]; then
            sed -i -E "0,/^[[:space:]]*<VirtualHost/s/^([[:space:]]*<VirtualHost[[:space:]]+[^>]*:)[0-9]+>/\1${port}>/" \
                "${stage}${site}" || return 1
        fi
        sed -i "s/^${env_key}=.*/${env_key}=${port}/" "${stage}${env_file}" || return 1
        printf -v "$env_key" '%s' "$port"
        return 0
    done
    return 0
}

# Restore one backup chosen from the list. A new backup is made first.
do_restore() {
    local copies=() entries=() copy_name stamp choice confirm entry copy_index stage
    local allowed restore_item unit old_uid old_gid

    if [[ ! -t 0 ]]; then
        log "ERROR: restore needs an interactive terminal -abort"
        exit 1
    fi
    if [ ! -f /etc/pydhcp/core/pydhcpd.py ]; then
        log "ERROR: pydhcp is not installed; run pysetup.sh first -abort"
        exit 1
    fi
    # The installer lock: an update in progress also pauses the cron
    (umask 077; : >> /var/lock/pysetup.lock)
    exec 204>>/var/lock/pysetup.lock
    if ! flock -n 204; then
        log "ERROR: pysetup.sh is running; try again later -abort"
        exit 1
    fi
    mapfile -t copies < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -type f -regextype posix-extended \
        -regex '.*/pybk_[0-9]{8}_[0-9]{6}[.]zip' 2>/dev/null | sort -r)
    if (( ${#copies[@]} == 0 )); then
        log "ERROR: no backups found in $backup_dir -abort"
        exit 1
    fi

    echo ""
    echo "==== PyDHCP Restore ===="
    for copy_index in "${!copies[@]}"; do
        copy_name="$(basename "${copies[$copy_index]}")"
        echo "$((copy_index + 1))) ${copy_name:5:4}-${copy_name:9:2}-${copy_name:11:2} ${copy_name:14:2}:${copy_name:16:2}:${copy_name:18:2}"
    done
    while true; do
        read -r -p "Select backup [Enter cancels]: " choice || {
            log "ERROR: cannot read backup selection -abort"
            exit 1
        }
        if [ -z "$choice" ]; then
            log "INFO: restore cancelled"
            return 0
        fi
        if [[ "$choice" =~ $UH_UINT ]] && (( ${#choice} <= 3 )) && (( choice >= 1 && choice <= ${#copies[@]} )); then
            break
        fi
        log "INFO: invalid backup selection -retry"
    done
    copy_name="$(basename "${copies[choice - 1]}")"
    stamp="${copy_name:5:4}-${copy_name:9:2}-${copy_name:11:2} ${copy_name:14:2}:${copy_name:16:2}:${copy_name:18:2}"

    # Work on a copy: the new backup can remove the oldest one by retention
    restore_tmp="$(mktemp -d /var/tmp/pybk-restore.XXXXXX)" || {
        log "ERROR: cannot create the restore folder -abort"
        exit 1
    }
    trap 'rm -rf -- "$restore_tmp"' EXIT
    stage="${restore_tmp}/stage"
    if ! cp -- "${copies[choice - 1]}" "${restore_tmp}/copy.zip"; then
        log "ERROR: cannot copy $copy_name -abort"
        exit 1
    fi
    if ! unzip -tq "${restore_tmp}/copy.zip" >/dev/null 2>&1; then
        log "ERROR: backup $copy_name is damaged -abort"
        exit 1
    fi
    if [[ -z "$ACL_PATH" ]]; then
        unzip -p "${restore_tmp}/copy.zip" "${pydhcp_env#/}" > "${restore_tmp}/pydhcp.env" 2>/dev/null || true
        load_pydhcp_env "${restore_tmp}/pydhcp.env" 'ACL_PATH' || true
        if [[ "$ACL_PATH" != /* ]]; then
            log "ERROR: cannot read ACL_PATH from the backup -abort"
            exit 1
        fi
    fi
    # Entries a backup may hold; anything else stops the restore
    allowed='^(etc/(pydhcp|unbound|webmin/pydhcp|webmin/pydns)/.*|etc/systemd/system/pydhcp(d\.service|-dns\.(service|path|timer))|etc/default/unbound|etc/(init\.d/pydhcpd|logrotate\.d/pydhcp|cron\.d/pydhcp)|(var/lib/pydhcp-dns|usr/share/webmin/pydhcp|usr/share/webmin/pydns|var/www/wpad)/.*|etc/apache2/(sites-(available|enabled)/wpad|ports)\.conf)$'
    mapfile -t entries < <(unzip -Z1 "${restore_tmp}/copy.zip")
    for entry in "${entries[@]}"; do
        [[ "/$entry" == "$ACL_PATH"/mac-*.txt && "${entry#"${ACL_PATH#/}"/}" != */* ]] && continue
        if [[ "$entry" =~ (^|/)\.\.(/|$) ]] || ! [[ "$entry" =~ $allowed ]]; then
            log "ERROR: [1/2] unexpected entry in backup: $entry"
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
    done
    if ! (umask 022; unzip -X -K -q "${restore_tmp}/copy.zip" -d "$stage"); then
        log "ERROR: cannot extract $copy_name -abort"
        exit 1
    fi
    if [ ! -f "${stage}${pydhcp_env}" ]; then
        log "ERROR: pydhcp.env missing from backup -abort"
        exit 1
    fi
    # With another BACKUP_DIR the next backups and updates would abort
    if ! (
        unset BACKUP_DIR ACL_PATH
        load_pydhcp_env "${stage}${pydhcp_env}" 'BACKUP_DIR ACL_PATH'
        [[ "${BACKUP_DIR:-}" == "$backup_dir" && -n "${ACL_PATH:-}" ]]
    ) >/dev/null 2>&1; then
        log "ERROR: [1/2] invalid pydhcp.env in the backup"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    # Another address or interface would leave the network without DHCP
    if ! (
        load_pydhcp_env "${stage}${pydhcp_env}" 'SERVER_IP INTERFACESv4'
        ip -4 -o addr show dev "$INTERFACESv4" | grep -qF " $SERVER_IP/"
    ) >/dev/null 2>&1; then
        log "ERROR: [1/2] the backup uses another LAN IP or interface"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi

    # A reinstall can give pydhcpd other ids: translate the ones in the backup
    old_gid=$(stat -c %g "${stage}${pydhcp_env}")
    old_uid=$(stat -c %u "${stage}/etc/pydhcp/core/pydhcpd.leases" 2>/dev/null || echo 0)
    if (( old_gid != 0 )); then
        find "${stage}/etc/pydhcp" -gid "$old_gid" -exec chgrp -h pydhcpd {} +
    fi
    if (( old_uid != 0 )); then
        find "${stage}/etc/pydhcp" -uid "$old_uid" -exec chown -h pydhcpd {} +
    fi
    # find does not follow links: a linked folder in the backup is never emptied
    find "$stage" -path "${stage}${installed_path}" -delete
    unset SERVER_IP WPAD_PORT
    if ! keep_port /etc/apache2/sites-available/wpad.conf "$pydhcp_env" WPAD_PORT; then
        log "ERROR: [1/2] cannot keep the current port"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    if [ -n "${WPAD_PORT:-}" ] && [ -f "${stage}/etc/pydhcp/core/pydhcpd.conf" ]; then
        load_pydhcp_env "${stage}${pydhcp_env}" 'SERVER_IP'
        if ! sed -i -E "s#(http://${SERVER_IP//./\\.}:)[0-9]+(/wpad\.pac)#\1${WPAD_PORT}\2#" \
            "${stage}/etc/pydhcp/core/pydhcpd.conf"; then
            log "ERROR: [1/2] cannot keep the current port"
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
    fi

    echo ""
    echo "This replaces the PyDHCP configuration and code, its DNS settings and"
    echo "the mac-*.txt lists in $ACL_PATH with the backup of $stamp."
    echo "Other projects that read those lists also see the change."
    echo "DHCP stops briefly. An empty or missing lease file is restored from backup."
    echo "A new backup is made first."
    read -r -p "Type RESTORE to continue: " confirm || {
        log "ERROR: cannot read confirmation -abort"
        exit 1
    }
    if [ "$confirm" != "RESTORE" ]; then
        log "INFO: restore cancelled"
        return 0
    fi

    do_backup

    # The lease scripts and serviceswatch respect these locks
    (umask 077; : >> /var/lock/pyleases.lock; : >> /var/lock/uhmleases.lock)
    exec 202>/var/lock/pyleases.lock 203>/var/lock/uhmleases.lock
    if ! flock -w 10 202 || ! flock -w 10 203; then
        log "ERROR: a lease script is running; try again later -abort"
        exit 1
    fi
    for unit in pydhcp-dns.path pydhcp-dns.timer pydhcp-dns.service pydhcpd.service; do
        if ! systemctl stop "$unit" || systemctl is-active --quiet "$unit"; then
            log "ERROR: cannot stop $unit -abort"
            exit 1
        fi
    done

    # An older lease list forgets addresses that are in use now
    [ -s /etc/pydhcp/core/pydhcpd.leases ] \
        && find "$stage" -path "${stage}/etc/pydhcp/core/pydhcpd.leases" -delete
    # Not restored: ports.conf and the rest of Unbound (shared with other
    # software) and the DNS state, which must match what Unbound holds now
    for restore_item in \
        /etc/pydhcp \
        "${stage}${ACL_PATH}"/mac-*.txt \
        /etc/systemd/system/pydhcpd.service \
        /etc/systemd/system/pydhcp-dns.service \
        /etc/systemd/system/pydhcp-dns.path \
        /etc/systemd/system/pydhcp-dns.timer \
        /etc/unbound/unbound.conf.d/forward.conf \
        /etc/unbound/unbound.conf.d/blockdns.conf \
        /etc/unbound/unbound.conf.d/allowdns.conf \
        /etc/default/unbound \
        /etc/init.d/pydhcpd \
        /etc/logrotate.d/pydhcp \
        /etc/cron.d/pydhcp \
        /etc/webmin/pydhcp \
        /usr/share/webmin/pydhcp \
        /etc/webmin/pydns \
        /usr/share/webmin/pydns \
        /var/www/wpad \
        /etc/apache2/sites-available/wpad.conf
    do
        restore_item="${restore_item#"$stage"}"
        [ -e "${stage}${restore_item}" ] || continue
        case "$restore_item" in
            */webmin/pydhcp|*/webmin/pydns|*/wpad|*/wpad.conf)
                if [ ! -e "$restore_item" ]; then
                    case "$restore_item" in
                        /etc/webmin/*) log "INFO: Webmin module $(basename "$restore_item") not installed, skipped" ;;
                        *.conf) log "INFO: WPAD not installed, skipped" ;;
                    esac
                    continue
                fi
                ;;
        esac
        if ! cp -a --remove-destination -T -- "${stage}${restore_item}" "$restore_item"; then
            log "ERROR: [1/2] cannot restore $(basename "$restore_item")"
            log "ERROR: [2/2] pydhcpd is stopped; run --restore again -abort"
            exit 1
        fi
    done

    # A failed update leaves the project cron paused; the restored one replaces it
    if [ -e "${stage}/etc/cron.d/pydhcp" ]; then
        rm -f -- /etc/cron.d/pydhcp.update-disabled || log "WARNING: cannot clear paused cron -alert"
    fi
    systemctl daemon-reload || log "WARNING: cannot reload systemd units -alert"
    systemctl reset-failed pydhcpd unbound 2>/dev/null || true
    for unit in unbound.service pydhcpd.service pydhcp-dns.path pydhcp-dns.timer; do
        systemctl is-enabled --quiet "$unit" || continue
        systemctl restart "$unit" || true
        sleep 1
        if ! systemctl is-active --quiet "$unit"; then
            log "ERROR: [1/2] $unit is not active after restore"
            log "ERROR: [2/2] run --restore with a known good backup -abort"
            exit 1
        fi
    done
    systemctl start pydhcp-dns.service || log "WARNING: cannot publish DNS names -alert"
    if [ -e /etc/apache2/sites-available/wpad.conf ] && systemctl is-active --quiet apache2; then
        systemctl reload apache2 || log "WARNING: cannot reload apache2 -alert"
    fi
    prune_backups
    log "INFO: restored the backup of $stamp"
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
env_specs=("$pydhcp_env root:pydhcpd 640")
# --restore must work when this file is missing or damaged
if [ "${1:-}" = "--restore" ]; then env_specs=(); fi
for env_spec in "${env_specs[@]}"; do
    read -r env_path env_owner_want env_perms_want <<< "$env_spec"
    if [ ! -f "$env_path" ]; then
        log "ERROR: $(basename "$env_path") not found -abort"
        exit 1
    fi
    env_owner=$(stat -c '%U:%G' "$env_path" 2>/dev/null)
    env_perms=$(stat -c '%a' "$env_path" 2>/dev/null)
    if [[ "$env_owner" != "$env_owner_want" ]] \
       || [[ "$env_perms" != "$env_perms_want" ]]; then
        if chown "$env_owner_want" "$env_path" 2>/dev/null \
           && chmod "$env_perms_want" "$env_path" 2>/dev/null; then
            log "INFO: $(basename "$env_path") perms fixed -fixed"
        else
            log "ERROR: cannot fix $(basename "$env_path") perms -abort"
            exit 1
        fi
    fi
done
unset env_specs env_spec env_path env_owner_want env_perms_want
unset env_owner env_perms

# LOAD_CONF
# Load the shared reader and select BACKUP_DIR and ACL_PATH
if ! source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/pydhcpenv.sh" 2>/dev/null; then
    log "ERROR: cannot load pydhcpenv.sh -abort"
    exit 1
fi
env_keys='BACKUP_DIR ACL_PATH'
unset BACKUP_DIR
# LOAD
# Read both keys for backups and allow a missing ACL_PATH on restore
if [ "${1:-}" = "--restore" ]; then
    BACKUP_DIR="/etc/bak/pydhcp"
    # Empty when the file cannot be read; do_restore takes it from the backup
    ACL_PATH="$(exec 2>/dev/null; log() { :; }
        load_pydhcp_env "$pydhcp_env" 'ACL_PATH' && printf '%s' "${ACL_PATH:-}")" || ACL_PATH=""
else
    load_pydhcp_env "$pydhcp_env" "$env_keys" || { log "ERROR: cannot load pydhcp.env -abort"; exit 1; }
fi

# KEY CHECK
# Check BACKUP_DIR and require ACL_PATH outside restore mode
key_errors=()
for env_key in ACL_PATH; do
    if [ "${1:-}" = "--restore" ]; then break; fi
    if ! grep -q "^${env_key}=" "$pydhcp_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    fi
done
if (( ${#key_errors[@]} > 0 )); then
    for key_error in "${key_errors[@]}"; do
        log "WARNING: $key_error -alert"
    done
    log "ERROR: ${#key_errors[@]} key(s) invalid in $(basename "$pydhcp_env") -abort"
    exit 1
fi
unset key_errors key_error env_key

backup_dir="/etc/bak/pydhcp"
if [[ "${BACKUP_DIR:-}" != "$backup_dir" ]] \
   || [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
    log "ERROR: BACKUP_DIR must be $backup_dir -abort"
    exit 1
fi
backup_zip="${backup_dir}/pybk_$(date +%Y%m%d_%H%M%S).zip"

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

case "${1:-}" in
    --install)
        log "INFO: pybk start..."
        register_cron || exit 1
        log "INFO: pybk done"
        exit 0
        ;;
    --uninstall)
        log "INFO: pybk start..."
        deregister_cron || exit 1
        log "INFO: pybk done"
        exit 0
        ;;
    --restore)
        log "INFO: pybk start..."
        do_restore
        log "INFO: pybk done"
        exit 0
        ;;
    "")
        log "INFO: pybk start..."
        ;;
    *)
        log "ERROR: invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--uninstall|--restore]"
        echo "Without arguments: create a backup"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# BACKUP
# ------------------------------------------------------------------------------

do_backup
prune_backups

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: pybk done"
