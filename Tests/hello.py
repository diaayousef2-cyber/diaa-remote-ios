"""Read only the unauthenticated greeting. Never transmit pairing credentials."""
import hashlib,json,socket,ssl,struct,sys
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ctx.check_hostname=False
ctx.verify_mode=ssl.CERT_NONE
ctx.minimum_version=ssl.TLSVersion.TLSv1_2
with socket.create_connection((sys.argv[1],47800),timeout=5) as raw, ctx.wrap_socket(raw) as link:
    print(link.version(), hashlib.sha256(link.getpeercert(True)).hexdigest())
    with link.makefile('rb') as f:
        length,kind=struct.unpack('>IB',f.read(5))
        assert kind==1 and 1<length<=65536
        row=json.loads(f.read(length-1))
        assert row['type']=='hello' and row['protocol']==1 and row['nonce']
        print({k:row.get(k) for k in ('server','version','transport','video')})
