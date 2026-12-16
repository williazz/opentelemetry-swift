#!/usr/bin/env python3
"""Records WebDriverAgent's MJPEG stream with each frame's arrival epoch, then writes a 30 fps CFR mp4 whose
time 0 is the first frame. usage: mjpeg_rec.py <url> <out.mp4>; prints {"first_frame_epoch_ms":..} then runs to SIGINT."""
import json, os, signal, subprocess, sys, tempfile, time, urllib.request

url, out = sys.argv[1], sys.argv[2]
tmp = tempfile.mkdtemp(prefix="mjrec-", dir=os.path.dirname(os.path.abspath(out)))
stop = {"now": False}
signal.signal(signal.SIGINT, lambda *_: stop.update(now=True))
signal.signal(signal.SIGTERM, lambda *_: stop.update(now=True))
stream = urllib.request.urlopen(url, timeout=30)
frames, buf = [], b""
while not stop["now"]:
    chunk = stream.read1(65536)
    if not chunk:
        break
    buf += chunk
    while True:
        start = buf.find(b"\xff\xd8")
        end = buf.find(b"\xff\xd9", start + 2) if start >= 0 else -1
        if start < 0 or end < 0:
            break
        jpeg, buf = buf[start:end + 2], buf[end + 2:]
        t = time.time() * 1000
        path = os.path.join(tmp, f"{len(frames):06d}.jpg")
        open(path, "wb").write(jpeg)
        if not frames:
            print(json.dumps({"first_frame_epoch_ms": int(t)}), flush=True)
        frames.append((path, t))
stream.close()
with open(os.path.join(tmp, "list.txt"), "w") as f:
    for i, (path, t) in enumerate(frames):
        nxt = frames[i + 1][1] if i + 1 < len(frames) else t + 40
        f.write(f"file '{path}'\nduration {(nxt - t) / 1000:.4f}\n")
    f.write(f"file '{frames[-1][0]}'\n")
subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0", "-i", os.path.join(tmp, "list.txt"),
                "-vf", "fps=30,scale=trunc(iw/2)*2:trunc(ih/2)*2", "-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p", out], check=True)
json.dump([t for _, t in frames], open(out + ".frames.json", "w"))
for path, _ in frames:
    os.remove(path)
os.remove(os.path.join(tmp, "list.txt"))
os.rmdir(tmp)
print(json.dumps({"frames": len(frames), "span_ms": frames[-1][1] - frames[0][1]}), file=sys.stderr)
