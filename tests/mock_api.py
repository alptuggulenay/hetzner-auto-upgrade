import json, os, sys, re
from http.server import BaseHTTPRequestHandler, HTTPServer
S={"status":"running","type":{"name":"cx23","disk":40,"architecture":"x86"},"aid":0}
AVAIL=os.environ.get("AVAIL","true")=="true"
SHUTDOWN_WORKS=os.environ.get("SHUTDOWN_WORKS","true")=="true"
CHANGE_FAIL=os.environ.get("CHANGE_FAIL","false")=="true"
TARGET_ARCH=os.environ.get("TARGET_ARCH","x86")
LOG=open(os.environ["CALLLOG"],"a")
def srv(): return {"id":1,"name":"cloudpanel","status":S["status"],"server_type":S["type"],"location":{"name":"hel1"}}
class H(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def send(self,code,obj):
        b=json.dumps(obj).encode(); self.send_response(code); self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
    def act(self,status="success"):
        S["aid"]+=1; return {"action":{"id":S["aid"],"status":status}}
    def do_GET(self):
        LOG.write("GET "+self.path+"\n"); LOG.flush(); p=self.path
        if p.startswith("/v1/servers?name="): return self.send(200,{"servers":[srv()] if p.endswith("cloudpanel") else []})
        if p.startswith("/v1/server_types?name="): return self.send(200,{"server_types":[{"name":"cx33","disk":80,"architecture":TARGET_ARCH,"locations":[{"id":3,"name":"hel1","deprecation":None,"available":AVAIL,"recommended":True},{"id":1,"name":"fsn1","deprecation":None,"available":True}]}]})
        if re.match(r"/v1/servers/1/actions/\d+$",p): return self.send(200,{"action":{"id":1,"status":"error" if (CHANGE_FAIL and S.get("lastchange")==int(p.rsplit('/',1)[1])) else "success"}})
        if p=="/v1/servers/1": return self.send(200,{"server":srv()})
        self.send(404,{"error":{"message":"not found"}})
    def do_POST(self):
        n=int(self.headers.get("Content-Length",0)); body=self.rfile.read(n).decode() if n else ""
        LOG.write("POST "+self.path+" "+body+"\n"); LOG.flush(); a=self.path.rsplit("/",1)[1]
        r=self.act()
        if a=="shutdown" and SHUTDOWN_WORKS: S["status"]="off"
        if a=="poweroff": S["status"]="off"
        if a=="poweron": S["status"]="running"
        if a=="change_type":
            if CHANGE_FAIL: S["lastchange"]=r["action"]["id"]
            else: S["type"]={"name":json.loads(body)["server_type"],"disk":80,"architecture":"x86"}
        self.send(201,r)
HTTPServer(("127.0.0.1",int(sys.argv[1])),H).serve_forever()
