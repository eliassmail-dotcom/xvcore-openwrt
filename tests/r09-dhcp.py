#!/usr/bin/env python3
"""Patch only the stock named LAN DHCP section; verify exact final rootfs policy."""
import pathlib
import shlex
import sys

KEYS = {"ra", "dhcpv6", "ra_slaac", "ra_flags"}
EXPECTED = {"ra": "disabled", "dhcpv6": "disabled"}

def tokens(line):
    return shlex.split(line, comments=True, posix=True)

def transform(text):
    lines = text.splitlines(keepends=True)
    sections = [i for i, line in enumerate(lines) if tokens(line)[:1] == ["config"]]
    lan = [i for i in sections if tokens(lines[i]) == ["config", "dhcp", "lan"]]
    if len(lan) != 1:
        raise ValueError("expected exactly one named dhcp lan section")
    start = lan[0]
    end = next((i for i in sections if i > start), len(lines))
    old = lines[start+1:end]
    interfaces = [tokens(line) for line in old if tokens(line)[:2] == ["option", "interface"]]
    if interfaces != [["option", "interface", "lan"]]:
        raise ValueError("unexpected LAN interface")
    kept = [line for line in old if not (len(tokens(line)) >= 2 and
            tokens(line)[0] in ("option", "list") and tokens(line)[1] in KEYS)]
    new = ["\toption ra 'disabled'\n", "\toption dhcpv6 'disabled'\n"]
    return "".join(lines[:start+1] + new + kept + lines[end:])

def verify(text):
    if transform(text) != text:
        raise ValueError("LAN DHCP config not canonical R09 safe policy")
    return text

def selftest():
    src = "config dnsmasq\n\toption domain 'lan'\nconfig dhcp 'lan'\n\toption interface lan\n\toption start 100\n\toption ra server\n\toption dhcpv6 server\n\toption ra_slaac 1\n\tlist ra_flags managed-config\n\tlist ra_flags other-config\nconfig dhcp wan\n\toption ra relay\n"
    out = transform(src)
    verify(out)
    assert "option start 100" in out and "option ra relay" in out
    assert "ra_slaac" not in out and "ra_flags" not in out
    assert out.count("option ra 'disabled'") == 1
    assert out.count("option dhcpv6 'disabled'") == 1
    for bad in (src.replace("config dhcp 'lan'", "config dhcp guest"),
                src + "\nconfig dhcp lan\n option interface lan\n",
                src.replace("option interface lan", "option interface guest")):
        try:
            transform(bad)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid input accepted")
    try:
        verify(src)
    except ValueError:
        pass
    else:
        raise AssertionError("unsafe config passed")
    print("R09 LAN DHCP policy fixtures PASS")

if __name__ == "__main__":
    if len(sys.argv) == 1:
        selftest()
    elif len(sys.argv) == 4 and sys.argv[1] == "patch":
        pathlib.Path(sys.argv[3]).write_text(transform(pathlib.Path(sys.argv[2]).read_text()))
    elif len(sys.argv) == 3 and sys.argv[1] == "verify":
        verify(pathlib.Path(sys.argv[2]).read_text())
        print("R09 final rootfs LAN DHCP policy PASS")
    else:
        raise SystemExit("usage: r09-dhcp.py [patch input output | verify input]")
