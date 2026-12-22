"""Compiles the app's core with the tests and runs them, on Windows and macOS."""
import os, pathlib, random, subprocess, sys, tempfile, zlib

root = pathlib.Path(__file__).resolve().parents[1]
os.chdir(root)
out = pathlib.Path("build")
out.mkdir(exist_ok=True)


def deflate_samples():
    """Raw deflate of every block kind, as the car's library could write it: plain TAB deflated."""
    rng = random.Random(7)
    lines = []
    for i in range(160):
        size = rng.choice([0, 1, 5, 80, 300, 2000, 9000, 70000 if i % 40 == 0 else 700])
        alphabet = rng.choice([2, 12, 60, 256])
        plain = bytearray(rng.randrange(alphabet) for _ in range(size))
        while size and len(plain) < size * 2 and rng.random() < 0.6:
            at = rng.randrange(len(plain))
            plain += plain[at:at + rng.randrange(3, 400)]
        packer = zlib.compressobj(rng.randrange(0, 10), zlib.DEFLATED, -15, 8, rng.choice(
            [zlib.Z_DEFAULT_STRATEGY, zlib.Z_FIXED, zlib.Z_HUFFMAN_ONLY, zlib.Z_RLE]))
        lines.append(bytes(plain).hex() + "\t" + (packer.compress(bytes(plain)) + packer.flush()).hex())
    (out / "deflate.txt").write_text("\n".join(lines) + "\n")


def run(*command):
    subprocess.run([str(part) for part in command], check=True)


deflate_samples()
# The interface needs Apple's frameworks: here it is only read for mistakes in its form.
run("swiftc", "-frontend", "-parse", *sorted(pathlib.Path("App").rglob("*.swift")))
binary = out / ("check.exe" if os.name == "nt" else "check")
sources = sorted(pathlib.Path("App/Core").glob("*.swift")) + sorted(pathlib.Path("Tests").glob("*.swift"))
with tempfile.TemporaryDirectory(prefix="diaa-swift-cache-") as cache:
    run("swiftc", "-swift-version", "5", "-D", "DEBUG", "-module-cache-path", cache, *sources, "-o", binary)
sys.exit(subprocess.run([str(binary.resolve())]).returncode)
