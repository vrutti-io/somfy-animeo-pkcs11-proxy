# Grammar-aware fuzzer for the daemon RPC parser (plain TCP endpoint).
# Usage: python3 tests/fuzz-rpc.py gck-rpc-private.h <port> [seed]
# Run against a daemon built with -fsanitize=address,undefined and check
# that it stays alive and logs no sanitizer reports.
import os, re, random, socket, struct, sys
calls = re.findall(r'\{GCK_RPC_CALL_(\w+), "\w+", "([^"]*)", "[^"]*"\}', open(sys.argv[1]).read())
ids = {n: i for i, n in enumerate(re.findall(r'^\tGCK_RPC_CALL_(\w+),', open(sys.argv[1]).read(), re.M))}
rnd = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
U32 = lambda v: struct.pack('>I', v & 0xffffffff)
U64 = lambda v: struct.pack('>Q', v & 0xffffffffffffffff)
def num(): return rnd.choice([0, 1, 2, 7, 0x10, 0x7fffffff, 0x80000000, 0xffffffff, 0xfffffffe, rnd.getrandbits(32)])
def barr():
    k = rnd.random()
    if k < .1: return U32(0xffffffff)
    if k < .3: return U32(num()) + os.urandom(rnd.randint(0, 16))
    d = os.urandom(rnd.randint(0, 64)); return U32(len(d)) + d
def tok(c):
    if c == 'u': return U64(rnd.choice([num(), rnd.getrandbits(64)]))
    if c in 'yzsv': return barr() if rnd.random() < .5 else os.urandom(rnd.randint(1, 8))
    if c == 'A':
        n = rnd.choice([0, 1, 3, num()]); out = U32(n)
        for _ in range(min(n, 6)):
            out += U32(rnd.choice([0, 0x100, 0x11, 0x2, num()])) + bytes([rnd.choice([0, 1, 2])]) + U32(rnd.choice([8, 4, num()])) + barr()
        return out
    if c == 'M': return U32(rnd.choice([0x1041, 0x1040, 0x0d, 0x09, num()])) + barr()
    return U32(num())
def frame(name, sig):
    body = U32(ids[name]) + U32(len(sig)) + sig.encode()
    for c in re.sub(r'[af]', '', sig):
        body += tok(c) if rnd.random() > .05 else os.urandom(rnd.randint(0, 12))
    if rnd.random() < .1: body = body[:rnd.randint(4, len(body))]
    return U32(len(body)) + body
port = int(sys.argv[2]); sent = 0
skip = {'C_WaitForSlotEvent'}
for conn in range(400):
    s = socket.create_connection(('127.0.0.1', port), timeout=2); s.sendall(os.urandom(8))
    try:
        for _ in range(25):
            n, sig = rnd.choice([c for c in calls if c[0] not in skip])
            s.sendall(frame(n, sig)); sent += 1
            hdr = s.recv(4)
            if len(hdr) < 4: break
            ln = struct.unpack('>I', hdr)[0]; got = 0
            while got < ln:
                b = s.recv(ln - got)
                if not b: break
                got += len(b)
    except (socket.timeout, ConnectionError): pass
    s.close()
# also a few raw garbage / oversize frames
for v in [0, 0x7fffffff, 0x01000001, 0xffffffff]:
    s = socket.create_connection(('127.0.0.1', port), timeout=2); s.sendall(os.urandom(8) + U32(v) + os.urandom(64)); s.close()
print('frames sent', sent)
