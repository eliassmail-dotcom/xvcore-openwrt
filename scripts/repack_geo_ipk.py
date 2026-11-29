#!/usr/bin/env python3
"""Repack the pinned official all-architecture PassWall IPK, not installed opkg state.
Only two mandatory dependency terms, package revision, and the geo updater change.
Preserve the exact remaining file contents and metadata. No installation or extraction.
"""
import argparse, copy, gzip, hashlib, io, pathlib, re, subprocess, tarfile, tempfile
PIN="e15b5f987ff8b19a6b3b248a5309af3553d4e48e52af0fdf4d25499ec5daafdc"
OLD="26.11.23-r1"
NEW="26.11.23-r2"
GEO={"v2ray-geoip","v2ray-geosite"}
UPDATER="usr/share/passwall2/rule_update.lua"
DISABLED=b'#!/usr/bin/lua\n-- Geo databases are intentionally absent in this static-only variant.\nio.stderr:write("GeoIP/GeoSite updates are disabled in the static-only package.\\n")\nos.exit(1)\n'
def norm(n):
    return n.removeprefix("./").rstrip("/")
def archive(b):
    with tarfile.open(fileobj=io.BytesIO(b),mode="r:*") as t:
        result={}
        for m in t.getmembers():
            n=norm(m.name)
            assert n not in result and not n.startswith("/") and ".." not in n.split("/"),"unexpected archive member"
            result[n]=(m,t.extractfile(m).read() if m.isfile() else None)
        return result
def write_archive(members,replacements):
    stream=io.BytesIO()
    with gzip.GzipFile(fileobj=stream,mode="wb",mtime=0) as gz:
        with tarfile.open(fileobj=gz,mode="w",format=tarfile.GNU_FORMAT) as t:
            for name,(info,data) in members.items():
                m=copy.copy(info)
                if name in replacements:
                    assert m.isfile()
                    data=replacements[name];m.size=len(data)
                t.addfile(m,io.BytesIO(data) if data is not None else None)
    return stream.getvalue()
def outer_read(p):
    b=p.read_bytes()
    if b.startswith(b"!<arch>\n"):
        names=subprocess.check_output(["ar","t",str(p)],text=True).splitlines()
        assert len(set(names))==len(names)
        return "ar",{n:subprocess.check_output(["ar","p",str(p),n]) for n in names},None
    members=archive(b)
    return "tar",{n:b for n,(m,b) in members.items() if m.isfile()},members
def outer_write(p,kind,members,old):
    if kind=="tar":
        p.write_bytes(write_archive(old,members))
    else:
        with tempfile.TemporaryDirectory() as d:
            for n,b in members.items():(pathlib.Path(d)/n).write_bytes(b)
            subprocess.run(["ar","rcD",str(p.resolve()),*members],cwd=d,check=True)
def change_control(text):
    def field(k):
        a=re.findall(r"(?m)^"+re.escape(k)+r": ([^\r\n]+)$",text)
        assert len(a)==1,"missing or duplicate field "+k
        return a[0]
    assert field("Package")=="luci-app-passwall2"
    assert field("Version")==OLD
    assert field("Architecture")=="all"
    depends=field("Depends")
    terms=[x.strip() for x in depends.split(",")]
    assert all(terms)
    names=[re.match(r"^[a-zA-Z0-9+_.-]+",x).group() for x in terms]
    assert all(names.count(x)==1 for x in GEO) and "geoview" in names
    # Refuse alternatives, complex version constraints or unexpected names for the two removals.
    assert all(x in terms for x in GEO)
    keep=[x for x in terms if x not in GEO]
    updated=text.replace("Version: "+OLD+"\n","Version: "+NEW+"\n",1)
    updated=updated.replace("Depends: "+depends+"\n","Depends: "+", ".join(keep)+"\n",1)
    assert updated!=text
    return updated,keep
def update_sums(b,old,new,algo):
    lines=b.decode().splitlines(keepends=True)
    count=0
    for i,line in enumerate(lines):
        fields=line.split(None,1)
        if len(fields)==2 and norm(fields[1].strip().lstrip("*"))==UPDATER:
            assert fields[0]==hashlib.new(algo,old).hexdigest()
            lines[i]=hashlib.new(algo,new).hexdigest()+line[len(fields[0]):];count+=1
    assert count==1,"checksum entry missing/duplicated"
    return "".join(lines).encode()
def verify_tree(original,new,changes):
    assert original.keys()==new.keys(),"file inventory changed"
    for n,(a,b) in original.items():
        x,y=new[n]
        assert (a.type,a.mode,a.uid,a.gid,a.linkname)==(x.type,x.mode,x.uid,x.gid,x.linkname),n
        assert y==changes.get(n,b),n
def repack(src,dst,verify_pin=True):
    if verify_pin: assert hashlib.sha256(src.read_bytes()).hexdigest()==PIN,"unexpected official package digest"
    kind,parts,outer=outer_read(src)
    assert set(parts)=={"debian-binary","control.tar.gz","data.tar.gz"},list(parts)
    assert parts["debian-binary"]==b"2.0\n"
    ctrl=archive(parts["control.tar.gz"]); data=archive(parts["data.tar.gz"])
    assert ctrl["control"][0].isfile() and data[UPDATER][0].isfile()
    old=data[UPDATER][1]
    assert b"geoip" in old.lower() and b"geosite" in old.lower(),"unexpected updater"
    newctrl,keep=change_control(ctrl["control"][1].decode())
    cchanges={"control":newctrl.encode()}
    for name,algo in (("md5sums","md5"),("sha256sums","sha256")):
        if name in ctrl:cchanges[name]=update_sums(ctrl[name][1],old,DISABLED,algo)
    dchanges={UPDATER:DISABLED}
    parts["control.tar.gz"]=write_archive(ctrl,cchanges)
    parts["data.tar.gz"]=write_archive(data,dchanges)
    outer_write(dst,kind,parts,outer)
    newkind,result,_=outer_read(dst)
    assert newkind==kind and result.keys()==parts.keys()
    assert result["debian-binary"]==b"2.0\n"
    verify_tree(ctrl,archive(result["control.tar.gz"]),cchanges)
    verify_tree(data,archive(result["data.tar.gz"]),dchanges)
    print("PASS: package format",kind,"version",NEW,"retained dependency count",len(keep),"payload members",len(data))
    print("PASS: original payload preserved except geo updater; control scripts preserved; GeoView retained")
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("original",type=pathlib.Path);p.add_argument("output",type=pathlib.Path);a=p.parse_args()
    assert a.original.resolve()!=a.output.resolve() and not a.output.exists()
    repack(a.original,a.output)
