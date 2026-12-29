#!/bin/bash
# maravento.com
#
################################################################################
#
# pyleases -- DHCP Leases & ACL Manager for pydhcpd
# FILE: tools/pyleases.sh
#
# USAGE:
# COMMAND                ACTION
# sudo bash pyleases.sh  Run (no arguments)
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
    local log_date="$(date '+%Y-%m-%d %H:%M:%S')"
    local log_msg="$log_date $1"
    if (( $# == 2 )); then
        log_msg+=$'\n'"$log_date $2"
    fi
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# log file perms (as installed by pysetup.sh)
[ -e "$log_file" ] || touch "$log_file" 2>/dev/null || true
log_stat=$(stat -c '%U %G %a' "$log_file" 2>/dev/null || true)
case "$log_stat" in
    ""|"pydhcpd pydhcpd 640") ;;
    *)
        if chown pydhcpd:pydhcpd "$log_file" 2>/dev/null &&
           chmod 640 "$log_file" 2>/dev/null; then
            log "INFO: pydhcp.log perms fixed -fixed"
        else
            log "WARNING: cannot fix pydhcp.log perms -alert"
        fi
        ;;
esac
unset log_stat

# prevent overlapping runs
# Waits up to 10 seconds for a run in progress. If the lock stays busy, this
# run did no work: it returns 75 without reporting done.
script_lock="/var/lock/$(basename "$0" .sh).lock"
if ! (umask 077; : >> "$script_lock") 2>/dev/null ||
   ! { exec 200>"$script_lock"; } 2>/dev/null; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
fi
script_lock_rc=0
flock -w 10 -E 75 200 || script_lock_rc=$?
if (( script_lock_rc == 75 )); then
    log "INFO: another pyleases execution is in progress -skip"
    exit 75
elif (( script_lock_rc != 0 )); then
    log "ERROR: cannot acquire pyleases lock -abort"
    exit 1
fi
unset script_lock_rc

# dependencies
if ! command -v awk >/dev/null 2>&1; then
    log "ERROR: awk is not installed -abort"
    exit 1
fi
for dep_pkg in python3 coreutils util-linux curl grep sed systemd unbound; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - one variable per thing validated; use directly with =~
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_NETMASK='^(0\.0\.0\.0|128\.0\.0\.0|192\.0\.0\.0|224\.0\.0\.0|240\.0\.0\.0|248\.0\.0\.0|252\.0\.0\.0|254\.0\.0\.0|255\.0\.0\.0|255\.128\.0\.0|255\.192\.0\.0|255\.224\.0\.0|255\.240\.0\.0|255\.248\.0\.0|255\.252\.0\.0|255\.254\.0\.0|255\.255\.0\.0|255\.255\.128\.0|255\.255\.192\.0|255\.255\.224\.0|255\.255\.240\.0|255\.255\.248\.0|255\.255\.252\.0|255\.255\.254\.0|255\.255\.255\.0|255\.255\.255\.128|255\.255\.255\.192|255\.255\.255\.224|255\.255\.255\.240|255\.255\.255\.248|255\.255\.255\.252|255\.255\.255\.254|255\.255\.255\.255)$'
UH_FQDN='^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$'
UH_DNS='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])(,(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9]))*$'
UH_UINT='^(0|[1-9][0-9]*)$'
UH_BOOL='^(true|false)$'
UH_MAC_RE='([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}'
UH_MAC="^${UH_MAC_RE}$"

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# IPv4 <-> integer. Callers validate with UH_IPV4 before calling, which
# rejects leading zeros. Ranges are compared as integers, so nothing below
# assumes a particular netmask or a three-octet prefix.
ip_to_int() {
    local octet_1 octet_2 octet_3 octet_4
    IFS='.' read -r octet_1 octet_2 octet_3 octet_4 <<< "$1"
    echo $(( (octet_1 << 24) + (octet_2 << 16) + (octet_3 << 8) + octet_4 ))
}

temp_files=()
pydhcpd_needs_restart=0
cleanup_temp() {
    local check_file
    for check_file in "${temp_files[@]+"${temp_files[@]}"}"; do
        rm -f "$check_file" 2>/dev/null
    done
    # Lockfile is NOT removed: deleting it creates a TOCTOU race
    # where two processes could flock different inodes of the same path.
    if [ "$pydhcpd_needs_restart" = "1" ]; then
        systemctl reset-failed pydhcpd 2>/dev/null || true
        systemctl is-active --quiet pydhcpd || systemctl start pydhcpd
    fi
}
trap cleanup_temp EXIT

verify_dhcp_service() {
    if ! systemctl is-active --quiet pydhcpd; then
        log "ERROR: pydhcpd is not running -abort"
        exit 1
    fi
}

# Sets owner and mode on the opened file, never through a symlink: the
# pydhcpd group can write /etc/pydhcp, so a path can be swapped for a link.
# With "report", a change to an existing file is logged as a repair.
# Usage: fix_dhcp_file <file> <owner> <group> <mode> [report]
fix_dhcp_file() {
    local fix_result
    if ! fix_result=$(python3 -I - "$1" "$2" "$3" "$4" <<'PY'
import grp, os, pwd, stat, sys
path, owner, group, mode = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4], 8)
try:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
except OSError:
    sys.exit(1)
try:
    st = os.fstat(fd)
    if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
        sys.exit(1)
    uid, gid = pwd.getpwnam(owner).pw_uid, grp.getgrnam(group).gr_gid
    changed = (st.st_uid, st.st_gid, stat.S_IMODE(st.st_mode)) != (uid, gid, mode)
    os.fchown(fd, uid, gid)
    os.fchmod(fd, mode)
finally:
    os.close(fd)
if changed:
    print("changed")
PY
    ); then
        log "ERROR: cannot set owner and mode of $(basename "$1") -abort"
        exit 1
    fi
    if [[ "${5:-}" == report && "$fix_result" == changed ]]; then
        log "INFO: $(basename "$1") perms fixed -fixed"
    fi
}

verify_dhcp_files() {
    local leases_report=report
    mkdir -p /etc/pydhcp
    if [ "$(stat -c '%U:%G %a' /etc/pydhcp)" != "root:$DAEMON_GROUP 1770" ]; then
        chown root:"$DAEMON_GROUP" /etc/pydhcp
        chmod 1770 /etc/pydhcp
        log "INFO: pydhcp perms fixed -fixed"
    fi
    if [ ! -f "$PYDHCPD_LEASES" ]; then
        leases_report=""
        if ! (set -C; umask 077; : > "$PYDHCPD_LEASES") 2>/dev/null; then
            log "ERROR: cannot create $(basename "$PYDHCPD_LEASES") -abort"
            exit 1
        fi
    fi
    fix_dhcp_file "$PYDHCPD_LEASES" "$DAEMON_USER" "$DAEMON_GROUP" 640 "$leases_report"
}

verify_dhcp_config() {
    if [ ! -f "$DHCPDv4_CONF" ]; then
        log "ERROR: pydhcpd.conf not found -abort"
        exit 1
    fi
    fix_dhcp_file "$DHCPDv4_CONF" root "$DAEMON_GROUP" 640 report
}

# ACL PREPARATION
# Canonical block -- copied byte for byte into every script that creates a
# directory or a list under /etc/acl. Prepare /etc/acl first, then only the
# subdirectory and the lists this script needs. Never recursive.
# Usage: acl_prepare <dir> <dir_mode> <file_mode> [file ...]
acl_prepare() {
    local acl_dir="$1" dir_mode="$2" file_mode="$3" acl_file
    shift 3

    # mkdir without -p fails when the directory already exists, so a success
    # means this run created it and no concurrent run did.
    if mkdir -m "$dir_mode" -- "$acl_dir" 2>/dev/null; then
        if ! chown root:root -- "$acl_dir"; then
            log "ERROR: cannot set owner of $acl_dir -abort"
            exit 1
        fi
        log "WARNING: created ACL directory $acl_dir -alert"
    elif [ -d "$acl_dir" ] && [ ! -L "$acl_dir" ]; then
        acl_fix_perms "$acl_dir" "$dir_mode"
    else
        log "ERROR: $acl_dir is not a regular directory -abort"
        exit 1
    fi

    for acl_file in "$@"; do
        # Checked before the redirection: noclobber only protects regular
        # files, and opening a FIFO for writing blocks until a reader shows up.
        if [ -L "$acl_file" ] || { [ -e "$acl_file" ] && [ ! -f "$acl_file" ]; }; then
            log "ERROR: $(basename "$acl_file") is not a regular file -abort"
            exit 1
        fi
        # noclobber makes the redirection fail when the file already exists,
        # and umask 077 keeps the new file closed until chmod sets its mode.
        if (set -C; umask 077; : > "$acl_file") 2>/dev/null; then
            if ! { chmod "$file_mode" -- "$acl_file" \
                && chown root:root -- "$acl_file"; }; then
                log "ERROR: cannot set perms of $(basename "$acl_file") -abort"
                exit 1
            fi
            log "WARNING: created empty $(basename "$acl_file") -alert"
        elif [ -f "$acl_file" ] && [ ! -L "$acl_file" ]; then
            acl_fix_perms "$acl_file" "$file_mode"
        else
            log "ERROR: $(basename "$acl_file") is not a regular file -abort"
            exit 1
        fi
    done
}

# Repairs mode and owner of an existing ACL object
acl_fix_perms() {
    local acl_path="$1" want_mode="$2" cur_mode cur_owner
    cur_mode=$(stat -c '%a' -- "$acl_path" 2>/dev/null) || {
        log "ERROR: cannot stat $acl_path -abort"; exit 1; }
    cur_owner=$(stat -c '%U:%G' -- "$acl_path" 2>/dev/null) || {
        log "ERROR: cannot stat $acl_path -abort"; exit 1; }
    [[ "$cur_mode" == "$want_mode" && "$cur_owner" == "root:root" ]] && return 0
    if ! { chmod "$want_mode" -- "$acl_path" \
        && chown root:root -- "$acl_path"; }; then
        log "ERROR: cannot fix $(basename "$acl_path") perms -abort"
        exit 1
    fi
    log "INFO: $(basename "$acl_path") perms fixed -fixed"
}

initialize_empty_files() {
    shopt -s nullglob
    local mac_lists=("$ACL_PATH"/mac-*.txt)
    shopt -u nullglob
    acl_prepare "$ACL_PATH" 700 600 "$ACL_MAC_LIMITED" "$ACL_MAC_UNLIMITED" \
        "${mac_lists[@]+"${mac_lists[@]}"}"
    acl_prepare "$ACL_DHCP_PATH" 700 600 "$ACL_BLOCK_FILE"
}

# DUPLICATE GUARD
# Aborts if the same MAC is listed in more than one ACL file
# check_duplicate() is the single guard against duplicate ACL entries. Called
# twice: right after initialize_empty_files (precondition -- catches a
# manually-edited/corrupt file before anything touches it) and again at the
# very end of the script (postcondition -- catches a bug in the processing
# done in between). Priority order: mac-*.txt (admin-owned, fatal on
# conflict) > blockdhcp.txt (owned by pydhcp itself, loses against mac-*.txt).
# clean_block_list() repeats the blockdhcp.txt cleanup before update_dhcp_conf, in case the move in dedup_mac_vs() failed.

# Silent self-defense: removes any active line from $1 whose MAC (field 2)
# either repeats within $1 itself or is already claimed by a higher-priority
# source among $3.. -- one pass, both checks share the same "seen" set.
dedup_mac_vs() {
    local acl_file="$1" acl_label="$2"; shift 2
    [ -f "$acl_file" ] || return 0
    local other_macs=""
    if (( $# > 0 )); then
        other_macs=$( { grep -hE '^#?a;' "$@" 2>/dev/null || true; } | awk -F';' '{print tolower($2)}' | sort -u )
    fi
    local tmp_file dropped_count mac_addr
    tmp_file=$(mktemp "${acl_file}.XXXXXX") || { log "ERROR: cannot create temp file; check space -abort"; exit 1; }
    temp_files+=("${tmp_file}")
    dropped_count=$(mktemp) || { log "ERROR: cannot create temp file; check /tmp -abort"; exit 1; }
    temp_files+=("${dropped_count}")
    awk -F';' -v others="$other_macs" -v outfile="$tmp_file" -v dropfile="$dropped_count" '
        BEGIN {
            n = split(others, arr, "\n")
            for (i = 1; i <= n; i++) if (arr[i] != "") seen[arr[i]] = 1
        }
        {
            if ($0 ~ /^a;/) {
                mac = tolower($2)
                if (mac in seen) { print mac >> dropfile; next }
                seen[mac] = 1
            }
            print >> outfile
        }
    ' "$acl_file"
    if [[ -s "$dropped_count" ]]; then
        if mv -fT -- "$tmp_file" "$acl_file"; then
            chmod 600 "$acl_file"
            while IFS= read -r mac_addr; do
                log "INFO: dup MAC $mac_addr in $acl_label -fixed"
            done < "$dropped_count"
        else
            while IFS= read -r mac_addr; do
                log "WARNING: duplicate MAC $mac_addr not removed -alert"
            done < "$dropped_count"
        fi
    fi
    rm -f "$tmp_file" "$dropped_count"
}

check_duplicate() {
    # mac-*.txt vs itself: fatal, admin must fix by hand
    shopt -s nullglob
    local acl_mac_files=("$ACL_PATH"/mac-*.txt)
    shopt -u nullglob
    if (( ${#acl_mac_files[@]} > 0 )); then
        local field_count field_name dup_macs dup_mac duplicate_message has_error=0
        for field_count in 2 3 4; do
            case $field_count in 2) field_name="MAC" ;; 3) field_name="IP" ;; 4) field_name="hostname" ;; esac
            if [[ "$field_count" == 2 || "$field_count" == 4 ]]; then
                dup_macs=$(cut -d';' -f"$field_count" "${acl_mac_files[@]}" 2>/dev/null | tr '[:upper:]' '[:lower:]' | sort | uniq -d)
            else
                dup_macs=$(cut -d';' -f${field_count} "${acl_mac_files[@]}" 2>/dev/null | sort | uniq -d)
            fi
            if [[ -n "$dup_macs" ]]; then
                while IFS= read -r dup_mac; do
                    [[ -z "$dup_mac" ]] && continue
                    duplicate_message="WARNING: duplicate $field_name $dup_mac -alert"
                    if (( ${#duplicate_message} + 20 > 80 )); then
                        log "WARNING: [1/2] $dup_mac" "WARNING: [2/2] duplicate $field_name -alert"
                    else
                        log "$duplicate_message"
                    fi
                    has_error=1
                done <<< "$dup_macs"
            fi
        done
        if (( has_error )); then
            log "ERROR: mac-*.txt duplicate entry -abort"
            exit 1
        fi
    fi

    # blockdhcp.txt vs itself and vs mac-*.txt (MAC only)
    dedup_mac_vs "$ACL_BLOCK_FILE" "blockdhcp.txt" "${acl_mac_files[@]}"
}

# IP RANGE GUARD
# Aborts if the configured ranges overlap or fall outside the subnet
# mac-*.txt IPs are administrator-assigned, with no dedicated range in
# pydhcp.env -- only SERV_INI_RANGE_BLOCK/SERV_END_RANGE_BLOCK (the
# blockdhcp pool) is defined there. A mac-*.txt IP landing inside it is
# always a misconfiguration. Unrelated to duplicate detection -- kept as
# its own guard, called alongside check_duplicate but never merged into it.
check_mac_ip_ranges() {
    shopt -s nullglob
    local mac_files=("$ACL_PATH"/mac-*.txt)
    shopt -u nullglob
    [[ ${#mac_files[@]} -eq 0 ]] && return
    local pool_start_int pool_end_int client_ip_int server_ip_int netmask_int network_int broadcast_int has_error=0
    pool_start_int=$(ip_to_int "$SERV_INI_RANGE_BLOCK"); pool_end_int=$(ip_to_int "$SERV_END_RANGE_BLOCK")
    server_ip_int=$(ip_to_int "$SERVER_IP"); netmask_int=$(ip_to_int "$SERV_MASK")
    network_int=$(( $(ip_to_int "$SERV_SUBNET") & netmask_int ))
    broadcast_int=$(( network_int | (0xFFFFFFFF ^ netmask_int) ))
    local mac_addr client_ip acl_status
    while IFS=';' read -r acl_status mac_addr client_ip _; do
        [[ "$acl_status" != "a" || -z "$client_ip" ]] && continue
        [[ "$client_ip" =~ $UH_IPV4 ]] || continue
        client_ip_int=$(ip_to_int "$client_ip")
        if (( (client_ip_int & netmask_int) != network_int )); then
            log "WARNING: $mac_addr: IP outside subnet -alert"
            has_error=1
        elif (( client_ip_int == network_int || client_ip_int == broadcast_int )); then
            log "WARNING: $mac_addr: IP is net/broadcast -alert"
            has_error=1
        elif (( client_ip_int == server_ip_int )); then
            log "WARNING: $mac_addr: IP same as SERVER_IP -alert"
            has_error=1
        elif (( client_ip_int >= pool_start_int && client_ip_int <= pool_end_int )); then
            log "WARNING: $mac_addr: IP inside blockdhcp pool -alert"
            has_error=1
        fi
    done < <(cat "${mac_files[@]}" 2>/dev/null)
    if (( has_error )); then
        log "ERROR: mac-*.txt IP conflict -abort"
        exit 1
    fi
}

# Normalizes every ACL list file before any parsing happens, then enforces
# the exact line format for that file. mac-*.txt belongs to the administrator,
# so a malformed line there aborts the run, naming the file and the line.
# blockdhcp.txt is written by this script alone and is self-healing -- a
# malformed line is dropped and the run continues, so one bad entry never
# stops the whole reload. This is line format only; repeated MAC/IP/hostname
# values are a separate concern, handled by check_duplicate().
#
# mac-*.txt / blockdhcp.txt: 4 fields, no epoch.
normalize_acl_file() {
    local acl_file="$1" line_pattern="${2:-}" validate_ip="${3:-1}" on_bad="${4:-abort}"
    local line_number=0 acl_line malformed_ip line_error tmp_file dropped_count=0

    [ -f "$acl_file" ] || return 0

    # Remove blank (now-empty) lines.
    if grep -q '^$' "$acl_file"; then
        sed -i '/^$/d' "$acl_file"
        log "INFO: $(basename "$acl_file") blank lines removed -fixed"
    fi

    if [[ -n "$line_pattern" ]]; then
        tmp_file=$(mktemp "${acl_file}.XXXXXX") || { log "ERROR: cannot create temp file; check space -abort"; exit 1; }
        temp_files+=("$tmp_file")
        while IFS= read -r acl_line || [ -n "$acl_line" ]; do
            line_number=$((line_number + 1))
            line_error=""
            if ! [[ "$acl_line" =~ $line_pattern ]]; then
                line_error="malformed line $line_number"
            elif [[ "$validate_ip" == "1" ]]; then
                malformed_ip="$(printf '%s' "$acl_line" | cut -d';' -f3)"
                if [[ -n "$malformed_ip" ]] && ! [[ "$malformed_ip" =~ $UH_IPV4 ]]; then
                    line_error="invalid IP on line $line_number"
                fi
            fi
            if [[ -z "$line_error" ]]; then
                printf '%s\n' "$acl_line" >> "$tmp_file"
                continue
            fi
            if [[ "$on_bad" == "abort" ]]; then
                log "ERROR: $line_error in $(basename "$acl_file") -abort"
                exit 1
            fi
            log "INFO: $(basename "$acl_file"): $line_error; removed -fixed"
            dropped_count=$((dropped_count + 1))
        done < "$acl_file"
        if (( dropped_count > 0 )); then
            if ! mv -fT -- "$tmp_file" "$acl_file"; then
                log "ERROR: cannot replace $(basename "$acl_file") -abort"
                exit 1
            fi
            chmod 600 "$acl_file"
            chown root:root "$acl_file"
        else
            rm -f "$tmp_file"
        fi
    fi

    # Ensure a trailing newline. tail -c1 grabs the last byte;
    # command substitution strips a trailing \n from its output, so
    # a non-empty result here means the last byte was NOT a newline.
    if [ -s "$acl_file" ] && [ -n "$(tail -c1 "$acl_file" 2>/dev/null)" ]; then
        log "INFO: adding trailing newline to $(basename "$acl_file") -fixed"
        printf '\n' >> "$acl_file"
    fi
}

# LIST ORDER
# Sorts a list by its key and drops lines repeated exactly
# Usage: order_acl_list <file> [sort options]
order_acl_list() {
    local acl_file="$1" tmp_file before_count after_count
    shift
    [ -s "$acl_file" ] || return 0
    tmp_file=$(mktemp "${acl_file}.XXXXXX") || { log "ERROR: cannot create temp file; check space -abort"; exit 1; }
    temp_files+=("$tmp_file")
    if ! sort "$@" -- "$acl_file" | uniq > "$tmp_file"; then
        log "ERROR: cannot sort $(basename "$acl_file") -abort"
        exit 1
    fi
    if [[ "$(md5sum < "$tmp_file")" == "$(md5sum < "$acl_file")" ]]; then
        rm -f -- "$tmp_file"
        return 0
    fi
    before_count=$(wc -l < "$acl_file")
    after_count=$(wc -l < "$tmp_file")
    if ! mv -fT -- "$tmp_file" "$acl_file"; then
        log "ERROR: cannot replace $(basename "$acl_file") -abort"
        exit 1
    fi
    chmod 600 "$acl_file"
    chown root:root "$acl_file"
    if (( before_count > after_count )); then
        log "INFO: $(basename "$acl_file"): $((before_count - after_count)) duplicate(s) removed -fixed"
    fi
}

normalize_acl_lists() {
    local mac_files=() check_file
    local mac_re="$UH_MAC_RE"
    local ip_re='[0-9.]+'
    local host_re='[A-Za-z0-9._-]{1,63}'
    # Fixed-address list: "#" is a valid way to deactivate an entry.
    local commentable_no_epoch_pattern="^#?a;${mac_re};${ip_re};${host_re};$"
    # blockdhcp.txt: no "#" variant -- a leading "#" is malformed there.
    local strict_no_epoch_pattern="^a;${mac_re};${ip_re};${host_re};$"

    shopt -s nullglob
    mac_files=("$ACL_PATH"/mac-*.txt)
    shopt -u nullglob
    for check_file in "${mac_files[@]}"; do
        normalize_acl_file "$check_file" "$commentable_no_epoch_pattern"
        order_acl_list "$check_file" -t';' -k3,3V
    done
    normalize_acl_file "$ACL_BLOCK_FILE" "$strict_no_epoch_pattern" 1 drop
    order_acl_list "$ACL_BLOCK_FILE" -V
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
pydhcp_env="/etc/pydhcp/pydhcp.env"
env_specs=("$pydhcp_env root:pydhcpd 640")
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
# Reads keys as data instead of sourcing the file, so a tampered or
# maliciously replaced env file cannot execute code.
if ! source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/pydhcpenv.sh" 2>/dev/null; then
    log "ERROR: cannot load pydhcpenv.sh -abort"
    exit 1
fi
env_keys='SERVER_IP SERV_SUBNET SERV_BROADCAST SERV_MASK SERV_INI_RANGE_BLOCK SERV_END_RANGE_BLOCK SERV_DNS SERV_DOMAIN ACL_PATH ACL_DHCP_PATH ACL_MAC_LIMITED ACL_MAC_UNLIMITED ACL_BLOCK_FILE PYDHCPD_LEASES CLEANUP_INTERVAL AUTHORIZED_LEASE_TIME QUARANTINE_DURATION WPAD_ENABLED WPAD_PORT PING_CHECK_ENABLED PING_TIMEOUT_SECONDS DHCPDv4_CONF DAEMON_USER DAEMON_GROUP'

# LOAD
# Reads pydhcp.env; a missing key is handled by the check below
load_pydhcp_env "$pydhcp_env" "$env_keys" || true

# KEY CHECK
# Collect every failure first, then decide -- a single abort reports them all
key_errors=()
for env_key in ACL_PATH ACL_DHCP_PATH ACL_MAC_LIMITED \
               ACL_MAC_UNLIMITED ACL_BLOCK_FILE PYDHCPD_LEASES DHCPDv4_CONF \
               DAEMON_USER DAEMON_GROUP; do
    if ! grep -q "^${env_key}=" "$pydhcp_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    fi
done
for env_key in WPAD_ENABLED PING_CHECK_ENABLED; do
    if ! grep -q "^${env_key}=" "$pydhcp_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    elif ! [[ "${!env_key}" =~ $UH_BOOL ]]; then
        key_errors+=("$env_key invalid boolean")
    fi
done
for env_key in SERVER_IP SERV_SUBNET SERV_BROADCAST SERV_INI_RANGE_BLOCK \
               SERV_END_RANGE_BLOCK; do
    if ! grep -q "^${env_key}=" "$pydhcp_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    elif ! [[ "${!env_key}" =~ $UH_IPV4 ]]; then
        key_errors+=("$env_key invalid IPv4")
    fi
done
if ! grep -q "^SERV_MASK=" "$pydhcp_env"; then
    key_errors+=("SERV_MASK missing line")
elif [[ -z "${SERV_MASK:-}" ]]; then
    key_errors+=("SERV_MASK not set")
elif ! [[ "$SERV_MASK" =~ $UH_NETMASK ]]; then
    key_errors+=("SERV_MASK invalid netmask")
fi
if ! grep -q "^SERV_DOMAIN=" "$pydhcp_env"; then
    key_errors+=("SERV_DOMAIN missing line")
elif [[ -z "${SERV_DOMAIN:-}" ]]; then
    key_errors+=("SERV_DOMAIN not set")
elif [[ ! "$SERV_DOMAIN" =~ $UH_FQDN ]] || (( ${#SERV_DOMAIN} > 253 )); then
    key_errors+=("SERV_DOMAIN invalid domain")
fi
if ! grep -q "^SERV_DNS=" "$pydhcp_env"; then
    key_errors+=("SERV_DNS missing line")
elif [[ -z "${SERV_DNS:-}" ]]; then
    key_errors+=("SERV_DNS not set")
elif ! [[ "$SERV_DNS" =~ $UH_DNS ]]; then
    key_errors+=("SERV_DNS invalid IPv4 list")
fi
for env_key in CLEANUP_INTERVAL AUTHORIZED_LEASE_TIME QUARANTINE_DURATION \
               PING_TIMEOUT_SECONDS; do
    if ! grep -q "^${env_key}=" "$pydhcp_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    elif ! [[ "${!env_key}" =~ $UH_UINT ]] || [[ "${!env_key}" == 0 ]]; then
        key_errors+=("$env_key invalid seconds")
    fi
done
if ! grep -q "^WPAD_PORT=" "$pydhcp_env"; then
    key_errors+=("WPAD_PORT missing line")
elif [[ -z "${WPAD_PORT:-}" ]]; then
    key_errors+=("WPAD_PORT not set")
elif ! [[ "$WPAD_PORT" =~ $UH_UINT ]] \
     || [ "${#WPAD_PORT}" -gt 5 ] \
     || [ "$WPAD_PORT" -lt 1 ] || [ "$WPAD_PORT" -gt 65535 ]; then
    key_errors+=("WPAD_PORT invalid port")
fi
if (( ${#key_errors[@]} > 0 )); then
    for key_error in "${key_errors[@]}"; do
        log "WARNING: $key_error -alert"
    done
    log "ERROR: ${#key_errors[@]} key(s) invalid in $(basename "$pydhcp_env") -abort"
    exit 1
fi
unset key_errors key_error env_key

# FALLBACK
# Keep defensive defaults after key validation
if [[ -z "${DAEMON_USER:-}" ]]; then
    log "WARNING: DAEMON_USER defaults to pydhcpd -fallback"
    DAEMON_USER="${DAEMON_USER:-pydhcpd}"
fi
if [[ -z "${DAEMON_GROUP:-}" ]]; then
    log "WARNING: DAEMON_GROUP defaults to pydhcpd -fallback"
    DAEMON_GROUP="${DAEMON_GROUP:-pydhcpd}"
fi
if [[ -z "${DHCPDv4_CONF:-}" ]]; then
    log "WARNING: DHCPDv4_CONF defaults to pydhcpd.conf -fallback"
    DHCPDv4_CONF="${DHCPDv4_CONF:-/etc/pydhcp/core/pydhcpd.conf}"
fi
if [[ -z "${PING_TIMEOUT_SECONDS:-}" ]]; then
    log "WARNING: PING_TIMEOUT_SECONDS defaults to 1s -fallback"
    PING_TIMEOUT_SECONDS="${PING_TIMEOUT_SECONDS:-1}"
fi
if [[ -z "${QUARANTINE_DURATION:-}" ]]; then
    log "WARNING: QUARANTINE_DURATION defaults to 60s -fallback"
    QUARANTINE_DURATION="${QUARANTINE_DURATION:-60}"
fi

# KEY GUARD
# Guard: SERVER_IP must never fall inside its own block-pool range -- pydhcpd.py
# rejects this at config load, but that only surfaces after this script has
# already stopped the daemon and rewritten pydhcpd.conf. Catching it here,
# before any destructive action, avoids leaving the daemon down over a config
# mistake that could have been caught up front.
server_ip_int=$(ip_to_int "$SERVER_IP")
if (( server_ip_int >= $(ip_to_int "$SERV_INI_RANGE_BLOCK") \
      && server_ip_int <= $(ip_to_int "$SERV_END_RANGE_BLOCK") )); then
    log "ERROR: SERVER_IP overlaps DHCP block range -abort"
    exit 1
fi

# ------------------------------------------------------------------------------
# DHCPD CONFIG
# ------------------------------------------------------------------------------

wpad_url="http://$SERVER_IP:$WPAD_PORT/wpad.pac"

wpad_ready=0
if [ "$WPAD_ENABLED" = true ]; then
    if wpad_http_code=$(curl -fsS --noproxy '*' --max-time 5 -o /dev/null --write-out '%{http_code}' "$wpad_url") \
       && [ "$wpad_http_code" = 200 ]; then
        wpad_ready=1
    else
        log "WARNING: WPAD_ENABLED=true but not served -alert"
    fi
fi

if (( wpad_ready )); then
    wpad_header="option wpad code 252 = text;"
    wpad_subnet="option wpad \"$wpad_url\";"
else
    wpad_header="#option wpad code 252 = text;"
    wpad_subnet="#option wpad \"$wpad_url\";"
fi

if [ "$PING_CHECK_ENABLED" = true ]; then
    ping_check_line="ping-check true;"
    ping_timeout_line="ping-timeout $PING_TIMEOUT_SECONDS;"
else
    ping_check_line="ping-check false;"
    ping_timeout_line=""
fi

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------

log "INFO: pyleases start..."

verify_dhcp_service
verify_dhcp_files
verify_dhcp_config
initialize_empty_files
normalize_acl_lists
check_duplicate
check_mac_ip_ranges

is_pydhcp() {
    leases_file="$PYDHCPD_LEASES"
    dhcp_conf="$DHCPDv4_CONF"
    dhcp_conf_temp=$(mktemp "/etc/pydhcp/.pydhcpd.conf.XXXXXX") || { log "ERROR: cannot create config temp; check /etc/pydhcp -abort"; exit 1; }
    temp_files+=("$dhcp_conf_temp")

    # Log lines below do not carry the function name -- they use short,
    # generic phrasing instead.
    read_leases() {
        # grep returns exit 1 on no-match, which is legitimate here and must
        # not abort the script. Disable pipefail for the duration of this
        # function and restore it on return -- restore only if it was
        # actually on before (a plain "set -o pipefail" would wrongly
        # re-enable it for a caller that had it off).
        local pipefail_was_on=0
        [[ "$(set +o | grep -c 'set -o pipefail')" == "1" ]] && pipefail_was_on=1
        set +o pipefail

        local temp_leases parsed_line=0
        temp_leases=$(mktemp "${leases_file}.XXXXXX") || { log "ERROR: cannot create temp file; check space -abort"; exit 1; }
        temp_files+=("$temp_leases")
        local current_lease="" lease_content=""

        while IFS= read -r acl_line; do
            if echo "$acl_line" | grep -qE '^lease [0-9.]+ \{$'; then
                current_lease="$acl_line"
                lease_content="$acl_line"$'\n'
                continue
            fi

            if [ -n "$current_lease" ]; then
                lease_content+="$acl_line"$'\n'
            fi

            if echo "$acl_line" | grep -q '^}$'; then
                if [ -n "$current_lease" ]; then
                    mac_address=$(echo "$lease_content" | grep -oE "$UH_MAC_RE" | head -1 | tr '[:upper:]' '[:lower:]')
                    ip_address=$(echo "$lease_content" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
                    host_candidate=$(echo "$lease_content" | grep -oE 'client-hostname "[^"]+"' | cut -d'"' -f2 | tr " " "_")
                    host_candidate=$(echo "$host_candidate" | tr -cd 'A-Za-z0-9._-' | cut -c1-63)
                    client_name="${host_candidate:-no_name_$(head -c100 /dev/urandom | sha1sum | head -c10)}"

                    if [[ -n "$ip_address" ]] && ! [[ "$ip_address" =~ $UH_IPV4 ]]; then
                        log "INFO: invalid lease IP $ip_address -skip"
                        ip_address=""
                    fi

                    if [[ -n "$mac_address" && -n "$ip_address" ]]; then
                        parsed_line=$((parsed_line + 1))
                        line_lease="a;$mac_address;$ip_address;$client_name;"

                        shopt -s nullglob
                        acl_mac_files=("$ACL_PATH"/mac-*.txt)
                        shopt -u nullglob
                        if [ ${#acl_mac_files[@]} -gt 0 ] && grep -qi "^a;${mac_address};" "${acl_mac_files[@]}" 2>/dev/null; then
                            echo "$lease_content" >> "$temp_leases"
                        elif [ ${#acl_mac_files[@]} -gt 0 ] && grep -qi "^#a;${mac_address};" "${acl_mac_files[@]}" 2>/dev/null; then
                            log "INFO: $mac_address deactivated (lease discarded)"
                        elif grep -qi "^a;${mac_address};" "$ACL_BLOCK_FILE" 2>/dev/null; then
                            log "INFO: $mac_address blocked (lease discarded)"
                        else
                            log "INFO: $mac_address blocked: $client_name"
                            echo "$line_lease" >> "$ACL_BLOCK_FILE"
                        fi
                    fi
                    current_lease=""
                    lease_content=""
                fi
            fi
        done < "$leases_file"

        local leases_kept=0
        [[ -s "$temp_leases" ]] && { leases_kept=$(grep -c '^lease ' "$temp_leases" 2>/dev/null) || true; }
        log "INFO: leases kept: $leases_kept"

        if [[ -s "$temp_leases" ]]; then
            if ! mv -fT -- "$temp_leases" "$leases_file"; then
                log "ERROR: cannot replace $(basename "$leases_file") -abort"
                exit 1
            fi
            fix_dhcp_file "$leases_file" "$DAEMON_USER" "$DAEMON_GROUP" 640
        elif (( parsed_line > 0 )); then
            if ! mv -fT -- "$temp_leases" "$leases_file"; then
                log "ERROR: cannot replace $(basename "$leases_file") -abort"
                exit 1
            fi
            fix_dhcp_file "$leases_file" "$DAEMON_USER" "$DAEMON_GROUP" 640
        elif [[ -s "$leases_file" ]]; then
            # Nothing was parsed at all: the file did not look like leases.
            # Truncating it here would throw away data over a parser failure.
            log "WARNING: pydhcpd.leases unreadable, file untouched -alert"
        fi

        # Restore pipefail to whatever it was before entering this function.
        # Explicit "if" + "return 0" so the function success does not
        # depend on the pipefail_was_on value being truthy.
        if (( pipefail_was_on )); then
            set -o pipefail
        fi
        return 0
    }

    # Log lines below do not carry the function name -- they use short,
    # generic phrasing instead.
    update_dhcp_conf() {
        local invalid_hostname
        echo "# pydhcpd Configuration
authoritative;
cleanup-interval $CLEANUP_INTERVAL;
abandon-lease-time $QUARANTINE_DURATION;
$wpad_header
server-identifier $SERVER_IP;
deny duplicates;
deny declines;
$ping_check_line
$ping_timeout_line
" >"$dhcp_conf_temp"

        shopt -s nullglob
        acl_files=("$ACL_PATH"/mac-*.txt)
        shopt -u nullglob
        if [ ${#acl_files[@]} -gt 0 ]; then
            acl_sources=$(cat "${acl_files[@]}")
        else
            acl_sources=""
        fi

        while IFS= read -r acl_line; do
            acl_status=$(echo "$acl_line" | cut -d ';' -f 1)
            mac_source=$(echo "$acl_line" | cut -d ';' -f 2)
            ip_source=$(echo "$acl_line" | cut -d ';' -f 3)
            user_source=$(echo "$acl_line" | cut -d ';' -f 4)
            if [[ $acl_status == "a" ]]; then
                # Validate every field before writing it into the config so an
                # ACL entry cannot inject arbitrary dhcpd directives.
                if ! [[ $mac_source =~ $UH_MAC ]]; then
                    log "INFO: invalid MAC $mac_source -skip"
                    continue
                fi
                if ! [[ "$ip_source" =~ $UH_IPV4 ]]; then
                    log "INFO: invalid IP $ip_source -skip"
                    continue
                fi
                if ! [[ $user_source =~ ^[A-Za-z0-9._-]{1,63}$ ]]; then
                    printf -v invalid_hostname '%q' "$user_source"
                    if (( ${#invalid_hostname} > 31 )); then
                        log "INFO: [1/2] $invalid_hostname" "INFO: [2/2] invalid hostname -skip"
                    else
                        log "INFO: invalid hostname $invalid_hostname -skip"
                    fi
                    continue
                fi
                echo "
host $user_source {
    hardware ethernet $mac_source;
    fixed-address $ip_source;
}" >>"$dhcp_conf_temp"
            fi
        done <<< "$acl_sources"

        echo '
class "blockdhcp" {
    match pick-first-value (option dhcp-client-identifier, hardware);
}' >>"$dhcp_conf_temp"

        # MACs active in mac-*.txt never join blockdhcp, even if
        # dedup_mac_vs() could not rewrite blockdhcp.txt
        local keep_macs
        keep_macs=$( { grep -hE '^a;' /dev/null "${acl_files[@]}" || [ "$?" -eq 1 ]; } |
            cut -d ';' -f 2 | tr '[:upper:]' '[:lower:]' | sort -u) || {
            log "ERROR: cannot read active MAC lists -abort"
            exit 1
        }
        {
            cut -d ';' -f 2 "$ACL_BLOCK_FILE" 2>/dev/null
            grep -h '^#a;' "$ACL_PATH"/mac-*.txt 2>/dev/null | cut -d ';' -f 2 || true
        } | grep -E "$UH_MAC" | tr '[:upper:]' '[:lower:]' | sort -u | grep -vxF -f <(printf '%s\n' "$keep_macs") \
          | while IFS= read -r mac_list; do
                printf 'subclass "blockdhcp" 1:%s;\n' "$mac_list" >>"$dhcp_conf_temp"
            done || true

        echo "" >>"$dhcp_conf_temp"

        echo "subnet $SERV_SUBNET netmask $SERV_MASK {
    $wpad_subnet
    option routers $SERVER_IP;
    option broadcast-address $SERV_BROADCAST;
    option domain-name-servers $SERV_DNS;
    option domain-name \"$SERV_DOMAIN\";
    min-lease-time $AUTHORIZED_LEASE_TIME;
    default-lease-time $AUTHORIZED_LEASE_TIME;
    max-lease-time $AUTHORIZED_LEASE_TIME;
    # Pool for unknown clients only — a blocked MAC gets no IP at all, and
    # authorized hosts use the fixed-address reservations above
    pool {
        min-lease-time $CLEANUP_INTERVAL;
        default-lease-time $CLEANUP_INTERVAL;
        max-lease-time $CLEANUP_INTERVAL;
        deny members of \"blockdhcp\";
        range $SERV_INI_RANGE_BLOCK $SERV_END_RANGE_BLOCK;
    }
}" >>"$dhcp_conf_temp"

        # Keep a backup of the previous config in case the new one is faulty.
        # -P copies a symlink as a symlink, so a restore can never read its target.
        if [ -f "$dhcp_conf" ]; then
            local bak_temp
            bak_temp=$(mktemp "${dhcp_conf}.bak.XXXXXX") || { log "ERROR: cannot create config backup; check /etc/pydhcp -abort"; exit 1; }
            temp_files+=("$bak_temp")
            if ! cp -fP -- "$dhcp_conf" "$bak_temp" || ! mv -fT -- "$bak_temp" "${dhcp_conf}.bak"; then
                log "ERROR: cannot back up pydhcpd.conf -abort"
                exit 1
            fi
        fi
        if ! mv -fT -- "$dhcp_conf_temp" "$dhcp_conf"; then
            log "ERROR: cannot replace $(basename "$dhcp_conf") -abort"
            exit 1
        fi
        fix_dhcp_file "$dhcp_conf" root "$DAEMON_GROUP" 640
    }

    # Log lines below do not carry the function name -- they use short,
    # generic phrasing instead.
    clean_block_list() {
        local removed_count=0 file_temp line_patterns
        file_temp=$(mktemp) || { log "ERROR: cannot create temp file; check /tmp -abort"; exit 1; }
        temp_files+=("${file_temp}")
        line_patterns=$(mktemp) || { log "ERROR: cannot create temp file; check /tmp -abort"; exit 1; }
        temp_files+=("${line_patterns}")
        shopt -s nullglob
        acl_mac_files=("$ACL_PATH"/mac-*.txt)
        shopt -u nullglob
        if [ ${#acl_mac_files[@]} -gt 0 ]; then
            { grep -hiE '^a;[0-9a-f:]+;' "${acl_mac_files[@]}" 2>/dev/null || true; } | cut -d ";" -f2 | tr '[:upper:]' '[:lower:]' | sort -u >"$file_temp"
        else
            : >"$file_temp"
        fi

        while read -r mac_actual; do
            [ -z "$mac_actual" ] && continue
            if ! [[ "$mac_actual" =~ $UH_MAC ]]; then
                log "INFO: malformed ACL mac $mac_actual -skip"
                continue
            fi
            if grep -qiF ";${mac_actual};" "$ACL_BLOCK_FILE" 2>/dev/null; then
                log "INFO: removing $mac_actual from blockdhcp (mac)"
                printf ';%s;\n' "$mac_actual" >> "$line_patterns"
                (( removed_count++ )) || true
            fi
        done <"$file_temp"

        if (( removed_count > 0 )); then
            local grep_rc=0 block_tmp
            block_tmp=$(mktemp "${ACL_BLOCK_FILE}.XXXXXX") || { log "ERROR: cannot create temp file; check space -abort"; exit 1; }
            temp_files+=("${block_tmp}")
            grep -viFf "$line_patterns" "$ACL_BLOCK_FILE" > "$block_tmp" || grep_rc=$?
            if (( grep_rc > 1 )); then
                log "WARNING: cannot filter blockdhcp.txt (rc=$grep_rc) -alert"
                rm -f "$block_tmp"
            else
                chmod 600 "$block_tmp"
                if ! mv -fT -- "$block_tmp" "$ACL_BLOCK_FILE"; then
                    log "ERROR: cannot replace $(basename "$ACL_BLOCK_FILE") -abort"
                    exit 1
                fi
            fi
        fi
        rm -f "$file_temp" "$line_patterns"
        if (( removed_count > 0 )); then
            log "INFO: removed $removed_count MAC(s) from blockdhcp.txt"
        fi
    }

    order_files_acl() {
        sort -V "$ACL_BLOCK_FILE" -o "$ACL_BLOCK_FILE"
        # mac-*.txt: sorted by IP (field 3). Purely cosmetic -- update_dhcp_conf()
        # and the pydhcpd.py host{} parsing are both order-independent.
        shopt -s nullglob
        local order_mac_files=("$ACL_PATH"/mac-*.txt)
        shopt -u nullglob
        local normalize_file
        for normalize_file in "${order_mac_files[@]}"; do
            sort -t';' -k3,3V "$normalize_file" -o "$normalize_file"
        done
    }

    clean_block_list

    systemctl stop pydhcpd || true
    if systemctl is-active --quiet pydhcpd; then
        log "ERROR: pydhcpd still active, stop failed -abort"
        exit 1
    fi
    pydhcpd_needs_restart=1
    read_leases
    order_files_acl
    update_dhcp_conf
    systemctl reset-failed pydhcpd 2>/dev/null || true
    systemctl start pydhcpd || true
    sleep 1
    if ! systemctl is-active --quiet pydhcpd; then
        log "WARNING: pydhcpd failed to start after rebuild -fallback"
        if [ -f "${dhcp_conf}.bak" ]; then
            if ! mv -fT -- "${dhcp_conf}.bak" "$dhcp_conf"; then
                log "ERROR: cannot restore $(basename "$dhcp_conf") -abort"
                exit 1
            fi
            fix_dhcp_file "$dhcp_conf" root "$DAEMON_GROUP" 640
            log "INFO: restored backup config, retrying start"
            systemctl reset-failed pydhcpd 2>/dev/null || true
            systemctl start pydhcpd || true
            sleep 1
            if ! systemctl is-active --quiet pydhcpd; then
                log "ERROR: pydhcpd failed to start with backup config -abort"
                exit 1
            else
                log "INFO: pydhcpd recovered with backup config -up"
            fi
        else
            log "ERROR: no backup config found -abort"
            exit 1
        fi
    fi
    pydhcpd_needs_restart=0
}

is_pydhcp

check_duplicate
check_mac_ip_ranges

count_active() { local active_count=0; active_count=$(grep -c '^a;' "$1" 2>/dev/null) || active_count=0; echo "$active_count"; }
log "INFO: blockdhcp=$(count_active "$ACL_BLOCK_FILE")|limited=$(count_active "$ACL_MAC_LIMITED")|unlimited=$(count_active "$ACL_MAC_UNLIMITED")"

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

python3 -I /etc/pydhcp/core/pydns.py --configure || {
    log "ERROR: cannot synchronize DNS configuration -abort"
    exit 1
}

log "INFO: pyleases done"
