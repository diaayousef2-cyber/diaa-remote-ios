"""Compile production session and wire logic against in-memory Apple service substitutes."""
import os,subprocess,pathlib,tempfile
root=pathlib.Path(__file__).resolve().parents[1]
os.chdir(root)
out=pathlib.Path("build")
out.mkdir(exist_ok=True)
def swift(name):return pathlib.Path("App",name+".swift").read_text(encoding="utf8")
def cut(text,start,end,replace=""):
    i=text.index(start)
    return text[:i]+replace+text[text.index(end,i):]
sources=sorted(str(p) for p in pathlib.Path("App").glob("*.swift"))
def run(*cmd):subprocess.run(cmd,check=True)
run("swiftc","-frontend","-parse",*sources)
session=swift("Session")
chart=swift("DriveChart")
chart="import Foundation\nstruct DriveChart {\n"+chart[chart.index("  let rows"):chart.index("  var body")]+"}\n"
(out/"DriveChart.swift").write_text(chart,encoding="utf8")
session= "import Foundation\n"+session[session.index("enum Page"):]
session=cut(session,"let content = UNMutableNotificationContent()","func play(","    }\n")
if os.sys.platform=="darwin":
    session="import CryptoKit\n"+session
else:
    session=cut(session,"let proof = HMAC","return [\"type\": \"auth\"","let proof=[UInt8](repeating:0,count:32)\n    ")
session=session.replace("UIDevice.current.name",'"Test iPad"')
link=swift("Link")
hexcode=link[link.index("func hex"):link.index("final class Link")]
# Preserve production callback, framing, backpressure and write paths. Supply only fake TLS setup.
transport=link[link.index("final class Link"):]
transport=cut(transport,"  func open(","  func consume(","""
  var sent=[Row]()
  static weak var lastOpened: Link?
  func open(_ endpoint:NWEndpoint,expected:String){pin="test-certificate";network=NWConnection();Self.lastOpened=self}
""")
transport=transport.replace("func send(_ row: Row) -> Bool {","func send(_ row: Row) -> Bool { sent.append(row)")
(out/"Session.swift").write_text(session,encoding="utf8")
(out/"Fakes.swift").write_text("import Foundation\n"+hexcode+transport+"\n"+pathlib.Path("Tests/Fakes.swift").read_text(encoding="utf8"),encoding="utf8")
exe=out/("check.exe" if os.name=="nt" else "check")
companion = swift("CompanionClient").replace("#if canImport(Combine)", "#if false")
(out/"CompanionClient.swift").write_text(companion,encoding="utf8")
with tempfile.TemporaryDirectory(prefix="diaa-swift-cache-") as cache:
    run("swiftc","-module-cache-path",cache,"App/Wire.swift","App/TripRoute.swift","App/Symbol.swift","App/PairingStore.swift","build/DriveChart.swift","build/Session.swift","build/CompanionClient.swift","build/Fakes.swift","Tests/main.swift","-o",str(exe))
run(str(exe.resolve()))
