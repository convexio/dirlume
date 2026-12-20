#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Disposable macOS fork/metadata/streaming duplicate investigation."""
from pathlib import Path
import argparse, ctypes, hashlib, json, os, shutil, stat, struct, subprocess, tempfile, time, zlib

ROOT = Path(__file__).resolve().parent
WORK = ROOT / ".work"
LIBC = ctypes.CDLL(None, use_errno=True)
LIBC.setxattr.argtypes = [ctypes.c_char_p,ctypes.c_char_p,ctypes.c_void_p,ctypes.c_size_t,ctypes.c_uint32,ctypes.c_int]
LIBC.getxattr.argtypes = LIBC.setxattr.argtypes
LIBC.getxattr.restype = ctypes.c_ssize_t
LIBC.listxattr.argtypes = [ctypes.c_char_p,ctypes.c_void_p,ctypes.c_size_t,ctypes.c_int]
LIBC.listxattr.restype = ctypes.c_ssize_t
def setxattr(path,name,data):
    buffer=ctypes.create_string_buffer(data,max(1,len(data)))
    if LIBC.setxattr(os.fsencode(path),name.encode(),buffer,len(data),0,0)!=0:
        raise OSError(ctypes.get_errno(),"setxattr")
def getxattr(path,name):
    size=LIBC.getxattr(os.fsencode(path),name.encode(),None,0,0,0)
    if size<0: raise OSError(ctypes.get_errno(),"getxattr size")
    buffer=ctypes.create_string_buffer(max(1,size))
    count=LIBC.getxattr(os.fsencode(path),name.encode(),buffer,size,0,0)
    if count<0: raise OSError(ctypes.get_errno(),"getxattr")
    return buffer.raw[:count]
def listxattr(path):
    size=LIBC.listxattr(os.fsencode(path),None,0,0)
    if size<0: raise OSError(ctypes.get_errno(),"listxattr size")
    buffer=ctypes.create_string_buffer(max(1,size))
    count=LIBC.listxattr(os.fsencode(path),buffer,size,0)
    if count<0: raise OSError(ctypes.get_errno(),"listxattr")
    return [name.decode() for name in buffer.raw[:count].split(b"\0") if name]

def canonical(data, resource=b""):
    envelope = b"DIRLUME-CONTENT\0v1\0"
    envelope += b"\x01" + len(data).to_bytes(8, "big") + data
    envelope += b"\x02" + len(resource).to_bytes(8, "big") + resource
    return hashlib.sha256(envelope).hexdigest()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, default=ROOT/"evidence"/"results.json")
    options = parser.parse_args()
    WORK.mkdir(exist_ok=True)
    binary = WORK/"hash-probe"
    subprocess.run(["xcrun","swiftc","-O","-swift-version","6","-target","arm64-apple-macos27.0",
                    str(ROOT/"HashProbe.swift"),"-o",str(binary)],check=True,capture_output=True)
    checks, observations = [], {}
    def check(name, condition):
        checks.append({"name":name,"passed":bool(condition)})
        if not condition: raise AssertionError(name)
    with tempfile.TemporaryDirectory(prefix="fixtures-",dir=WORK) as directory:
        root = Path(directory)
        data = b"same logical content"
        fixtures = {"plain":data,"copy":data,"resource-a":data,"resource-b":data,
                    "xattr":data,"tags":data,"mode":data,"acl":data,
                    "empty":b"","empty-fork":b"","framed-a":b"a","framed-b":b"ab"}
        for name, content in fixtures.items(): (root/name).write_bytes(content)
        forks={"resource-a":b"A"*150000,"resource-b":b"B"*150000,
               "empty-fork":b"","framed-a":b"bc","framed-b":b"c"}
        for name, content in forks.items(): setxattr(root/name,"com.apple.ResourceFork",content)
        setxattr(root/"xattr","org.dirlume.spike",b"unique-state")
        import plistlib
        setxattr(root/"tags","com.apple.metadata:_kMDItemUserTags",plistlib.dumps(["DirlumeSynthetic\n0"],fmt=plistlib.FMT_BINARY))
        (root/"mode").chmod(0o600)
        acl = subprocess.run(["chmod","+a","everyone allow read",str(root/"acl")],capture_output=True)
        observations["aclSetupExit"] = acl.returncode
        os.link(root/"plain",root/"hardlink")
        libc = ctypes.CDLL(None,use_errno=True)
        clone_result = libc.clonefile(os.fsencode(root/"plain"),os.fsencode(root/"clone"),0)
        observations["cloneCreation"] = {"result":clone_result,"errno":ctypes.get_errno() if clone_result else 0}
        os.symlink("plain",root/"symlink")
        def inspect(name, mutation=None):
            command=[str(binary),str(root/name)]
            if mutation: command.append(mutation)
            record=json.loads(subprocess.run(command,check=True,capture_output=True,text=True).stdout)
            observations[name+("-mutated-"+mutation if mutation else "")]=record
            return record
        records={name:inspect(name) for name in fixtures}
        for name, content in fixtures.items():
            check("independent framed digest "+name,records[name]["digest"]==canonical(content,forks.get(name,b"")))
        for name in ["copy","xattr","tags","mode","acl"]:
            check("same content despite metadata "+name,records["plain"]["digest"]==records[name]["digest"])
        check("resource fork differentiates content",records["resource-a"]["digest"]!=records["resource-b"]["digest"])
        check("empty and absent logical fork equivalent",records["empty"]["digest"]==records["empty-fork"]["digest"])
        check("framing prevents fork-boundary ambiguity",records["framed-a"]["digest"]!=records["framed-b"]["digest"])
        check("hardlink same object",os.lstat(root/"hardlink").st_ino==os.lstat(root/"plain").st_ino)
        check("hardlink digest same",inspect("hardlink")["digest"]==records["plain"]["digest"])
        if clone_result==0:
            check("clone distinct object",os.lstat(root/"clone").st_ino!=os.lstat(root/"plain").st_ino)
            check("clone logical content same",inspect("clone")["digest"]==records["plain"]["digest"])
        check("symlink rejected",inspect("symlink")["status"]=="rejected")
        (root/"folder").mkdir()
        check("directory rejected",inspect("folder")["status"]=="rejected")
        original=b"A"*(4*1024*1024)
        changed=bytearray(original); changed[len(changed)//2]=0x42
        (root/"sample-a").write_bytes(original); (root/"sample-b").write_bytes(changed)
        def sample(content): return hashlib.sha256(content[:65536]+content[-65536:]).hexdigest()
        check("staged samples can collide",sample(original)==sample(changed))
        check("full hashes disambiguate sample collision",inspect("sample-a")["digest"]!=inspect("sample-b")["digest"])
        (root/"mutation-data").write_bytes(original)
        check("same-size mutation rejected",inspect("mutation-data","data")["status"]=="rejected")
        (root/"mutation-resource").write_bytes(original)
        check("resource mutation rejected",inspect("mutation-resource","resource")["status"]=="rejected")
        (root/"mutation-grow").write_bytes(original)
        grown=inspect("mutation-grow","grow")
        check("growth beyond declared length rejected",grown["status"]=="rejected")
        check("growth read bound",grown["bytesRead"]<=len(original)+1)
        (root/"mutation-cancel").write_bytes(original)
        cancelled=inspect("mutation-cancel","cancel")
        check("cooperative cancellation checkpoint",cancelled["status"]=="cancelled")
        check("cancelled hash not published",cancelled.get("digest","")=="")
        check("cancel at chunk boundary",cancelled["bytesRead"]<=65536)
        (root/"sparse").write_bytes(b"")
        with (root/"sparse").open("r+b") as stream: stream.truncate(4*1024*1024)
        (root/"zeros").write_bytes(b"\0"*(4*1024*1024))
        check("sparse representation does not change content",inspect("sparse")["digest"]==inspect("zeros")["digest"])
        check("bounded hash buffer",all(r.get("maxBufferBytes",65536)<=65536 for r in observations.values() if isinstance(r,dict)))
        metadata={}
        for name in ["plain","copy","xattr","tags","mode","acl"]:
            p=root/name; s=p.stat()
            attrs={key:hashlib.sha256(getxattr(p,key)).hexdigest() for key in listxattr(p)}
            acl_text=subprocess.run(["ls","-lde",str(p)],capture_output=True,text=True,check=True).stdout.splitlines()[1:]
            metadata[name]={"mode":stat.S_IMODE(s.st_mode),"xattrs":attrs,"aclEntries":acl_text}
        observations["metadata"]=metadata
        check("xattr state difference observed",metadata["plain"]["xattrs"]!=metadata["xattr"]["xattrs"])
        check("tag state difference observed",metadata["plain"]["xattrs"]!=metadata["tags"]["xattrs"])
        check("mode difference observed",metadata["plain"]["mode"]!=metadata["mode"]["mode"])
        if acl.returncode==0: check("ACL difference observed",metadata["plain"]["aclEntries"]!=metadata["acl"]["aclEntries"])
        # Controlled inline zlib decmpfs fixture, independently read back through the OS.
        payload=b"compressible-fixture-"*1024
        compressed=root/"compressed"; compressed.write_bytes(b"")
        compression={"format":"decmpfs-inline-zlib-type3","attempted":True}
        try:
            setxattr(compressed,"com.apple.decmpfs",struct.pack("<IIQ",0x636d7066,3,len(payload))+zlib.compress(payload))
            os.chflags(compressed,0x20)
            s=compressed.stat()
            compression.update(flag=bool(s.st_flags&0x20),logicalBytes=s.st_size,allocatedBytes=s.st_blocks*512,
                               readbackMatches=compressed.read_bytes()==payload)
            if compression["flag"] and compression["readbackMatches"]:
                (root/"uncompressed").write_bytes(payload)
                check("verified compressed logical content",inspect("compressed")["digest"]==inspect("uncompressed")["digest"])
                compression["verified"]=True
            else: compression["verified"]=False
        except OSError as error:
            compression.update(verified=False,errno=error.errno)
        finally:
            try: os.chflags(compressed,0)
            except OSError: pass
        observations["compression"]=compression
    sources={name:hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in ["HashProbe.swift","run.py"]}
    report={"schemaVersion":1,"contentDefinition":"dirlume-forks-v1","collectedAt":time.time(),
            "environment":{"os":subprocess.check_output(["sw_vers","-productVersion"],text=True).strip(),"euidIsRoot":os.geteuid()==0},
            "checks":checks,"passed":len(checks),"observations":observations,"sourceSHA256":sources,
            "unverified":["real online-only provider fixture","different file owner","resource forks over UInt32 offsets","other compression storage types","filesystem/provider matrix"]}
    options.output.parent.mkdir(parents=True,exist_ok=True)
    options.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(json.dumps({"checks":len(checks),"passed":len(checks),"compressionVerified":compression.get("verified")}))

if __name__=="__main__": main()
