#!/bin/sh
# R09: no working IPv6 uplink; apply before first network start and in isolated restore staging.
set -eu
LC_ALL=C; export LC_ALL
# Independent raw-file check: do not let an uncommitted UCI delta mask a bad sealed file.
# Only inspect the named policy sections; unrelated interfaces/options remain intact.
file_policy() {
    awk '
    function unquote(s) {gsub(/[\047"]/,"",s);return s}
    $1=="config" {
        section=unquote($3); type=unquote($2)
        if(section=="lan") {lan++; if(type!="dhcp") bad=1}
        next
    }
    section=="lan" && ($1=="option" || $1=="list") {
        k=unquote($2); v=unquote($3)
        if(k=="interface"){iface++; if($1!="option" || v!="lan") bad=1}
        if(k=="ra"){ra++; if($1!="option" || v!="disabled") bad=1}
        if(k=="dhcpv6"){dhcpv6++; if($1!="option" || v!="disabled") bad=1}
        if(k=="ra_slaac" || k=="ra_flags") bad=1
    }
    END {exit !(lan==1 && iface==1 && ra==1 && dhcpv6==1 && !bad)}
    ' "$1/dhcp" &&
    awk '
    function unquote(s) {gsub(/[\047"]/,"",s);return s}
    $1=="config" {
        section=unquote($3); type=unquote($2)
        if(section=="lan"){lan++;if(type!="interface") bad=1}
        if(section=="globals"){globals++;if(type!="globals") bad=1}
        next
    }
    ($1=="option" || $1=="list") {
        k=unquote($2)
        if((section=="lan" && k=="ip6assign") || (section=="globals" && k=="ula_prefix")) bad=1
    }
    END {exit !(lan==1 && globals<=1 && !bad)}
    ' "$1/network"
}
verify_only=0
UCI_CONFIG_DIR=/etc/config
if [ "$#" -eq 0 ]; then
    uc() { command uci "$@"; }
elif [ "$#" -eq 1 ] && [ "$1" = --verify ]; then
    verify_only=1
    uc() { command uci "$@"; }
elif [ "$#" -eq 2 ] && [ "$1" = --verify-files ]; then
    case "$2" in /tmp/xvcore-r09-stage-*/etc/config) ;; *) exit 64;; esac
    file_policy "$2"; exit $?
elif [ "$#" -eq 3 ] && [ "$1" = --staging ]; then
    UCI_CONFIG_DIR=$2; UCI_SAVE_DIR=$3
    case "$UCI_CONFIG_DIR:$UCI_SAVE_DIR" in /tmp/xvcore-r09-stage-*/etc/config:/tmp/xvcore-r09-stage-*/delta) ;; *) exit 64;; esac
    base=${UCI_CONFIG_DIR%/etc/config}
    [ "$UCI_SAVE_DIR" = "$base/delta" ] && [ -d "$UCI_CONFIG_DIR" ] && [ -d "$UCI_SAVE_DIR" ] || exit 64
    if [ -d /etc/config ]; then changes=$(uci changes) || exit 65; [ -z "$changes" ] || exit 65; fi
    for p in /tmp/.uci/* /tmp/run/rpcd/uci-*/*; do [ ! -e "$p" ] || [ ! -s "$p" ] || exit 65; done
    # -P sets CLI_FLAG_NOCOMMIT in pinned libuci; -t changes savedir without disabling commit.
    uc() { command uci -c "$UCI_CONFIG_DIR" -C "$UCI_CONFIG_DIR" -t "$UCI_SAVE_DIR" "$@"; }
else exit 64; fi
[ "$(uc -q get dhcp.lan)" = dhcp ]
[ "$(uc -q get dhcp.lan.interface)" = lan ]
[ "$(uc -q get network.lan)" = interface ]
effective_policy(){
    [ "$(uc -q get dhcp.lan.ra || :)" = disabled ] &&
    [ "$(uc -q get dhcp.lan.dhcpv6 || :)" = disabled ] &&
    ! uc -q get dhcp.lan.ra_slaac >/dev/null &&
    ! uc -q get dhcp.lan.ra_flags >/dev/null &&
    ! uc -q get network.globals.ula_prefix >/dev/null &&
    ! uc -q get network.lan.ip6assign >/dev/null
}
if effective_policy && file_policy "$UCI_CONFIG_DIR"; then exit 0; fi
[ "$verify_only" = 0 ] || exit 1
uc set dhcp.lan.ra=disabled
uc set dhcp.lan.dhcpv6=disabled
for opt in dhcp.lan.ra_slaac dhcp.lan.ra_flags network.globals.ula_prefix network.lan.ip6assign; do
    if uc -q get "$opt" >/dev/null; then uc delete "$opt"; fi
done
uc commit dhcp
uc commit network
effective_policy
file_policy "$UCI_CONFIG_DIR"
