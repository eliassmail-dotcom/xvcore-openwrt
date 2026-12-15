"""P1.2 B HTTPS S3 adapter; no automatic retries, redirects or multipart."""
import http.client
import re
import ssl
import urllib.parse
import xml.etree.ElementTree as ET
import publisher as p
import manifest
from publication import Object,StorageError,Unconfirmed

HOST="storage.yandexcloud.net"

class YC:
    def __init__(self,e,credentials,connection=None,signer=None,observer=None):
        p.need(e["origin"]==p.ENDPOINT+"/"+e["bucket"],"fixed YC origin")
        self.e=e
        self.credentials=credentials
        self.connection=connection or (lambda: http.client.HTTPSConnection(HOST,timeout=60,context=ssl.create_default_context()))
        self.signer=signer or self.sign
        self.observer=observer
    def sign(self,method,path,headers,data):
        from botocore.auth import S3SigV4Auth
        from botocore.awsrequest import AWSRequest
        req=AWSRequest(method=method,url="https://"+HOST+path,data=data,headers=headers)
        S3SigV4Auth(self.credentials,"s3","ru-central1").add_auth(req)
        return dict(req.headers.items())
    def path(self,key):
        suffix=key[len(manifest.PREFIX):] if key.startswith(manifest.PREFIX) else ""
        p.need(key==p.LATEST or re.fullmatch(r"R[0-9]{2,6}-[1-9][0-9]{0,9}-[0-9a-f]{64}/(?:sysupgrade\.bin|release\.json)",suffix),"object namespace")
        return "/"+self.e["bucket"]+"/"+urllib.parse.quote(key,safe="/-_.")
    def request(self,method,key,limit,data=None,headers=None,public=False):
        path=self.path(key)
        h={"Host":HOST,"Accept-Encoding":"identity","Cache-Control":"no-cache"}
        h.update(headers or {})
        if not public: h=self.signer(method,path,h,data)
        conn=self.connection()
        try:
            conn.request(method,path,body=data,headers=h)
            r=conn.getresponse()
            if self.observer is not None:
                self.observer(method,key,public,r.status,{k:r.getheader(k) for k in ('ETag','x-amz-version-id','x-amz-request-id','Cache-Control','Content-Length')})
            if r.status not in (200,201):
                body=r.read(8193)
                code="HTTPError"
                if len(body)<=8192:
                    try:
                        parsed=ET.fromstring(body)
                        candidate=parsed.findtext("Code","HTTPError")
                        if re.fullmatch(r"[A-Za-z0-9]{1,64}",candidate): code=candidate
                    except ET.ParseError: pass
                # 5xx response to a write can be ambiguous.
                if method=="PUT" and r.status>=500: raise Unconfirmed("write server error")
                raise StorageError(r.status,code)
            if method=="PUT":
                r.read(8193)
                return None
            n=r.getheader("Content-Length")
            p.need(n is not None and n.isdigit() and int(n)<=limit,"response size")
            body=r.read(limit+1)
            p.need(len(body)==int(n) and len(body)<=limit,"incomplete response")
            return Object(body,r.getheader("ETag") or "",r.getheader("x-amz-version-id") or "")
        except (OSError,http.client.HTTPException) as ex:
            if method=="PUT": raise Unconfirmed("write transport error") from ex
            raise StorageError(0,"TransportError") from ex
        finally: conn.close()
    def get(self,key,max_bytes,public=False):
        return self.request("GET",key,max_bytes,public=public)
    def put(self,key,data,match=None,none_match=None,cache="no-store"):
        p.need((match is None)!=(none_match is None),"exactly one write precondition")
        p.need(none_match is None or none_match=="*","create-only header")
        if key!=p.LATEST: p.need(match is None and none_match=="*","immutable create only")
        p.need(0<len(data)<=manifest.MAX_IMAGE,"single PUT size")
        headers={"Content-Length":str(len(data)),"Content-Type":"application/json" if key.endswith(".json") else "application/octet-stream","Cache-Control":cache}
        if match is not None:
            Object(b"",match)
            headers["If-Match"]=match
        else: headers["If-None-Match"]="*"
        return self.request("PUT",key,0,data,headers)
