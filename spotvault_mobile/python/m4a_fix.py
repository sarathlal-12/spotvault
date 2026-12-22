"""Turn a fragmented MP4 audio file into a normal one, in pure Python.

Phones have no FFmpeg, so yt-dlp saves YouTube's DASH audio and SoundCloud's
streamed AAC exactly as they arrive: fragmented MP4 (moov + many moof/mdat
pairs). iPhone plays that fine, but Android's player only sees the first
fragment (a 10-second song). FFmpeg's fix on the PC rewrites such files into a
plain MP4 with one sample table; this does the same for a single audio track.

    defragment(path) -> True if the file was rewritten.
"""
import os
import struct

CONTAINERS = {b"moov", b"trak", b"mdia", b"minf", b"stbl", b"mvex", b"moof", b"traf", b"dinf", b"edts", b"udta"}


def _boxes(data, start=0, end=None):
    """Yield (type, box_start, payload_start, box_end) for boxes in data[start:end]."""
    end = len(data) if end is None else end
    pos = start
    while pos + 8 <= end:
        size, typ = struct.unpack(">I4s", data[pos:pos + 8])
        header = 8
        if size == 1:
            size = struct.unpack(">Q", data[pos + 8:pos + 16])[0]
            header = 16
        elif size == 0:
            size = end - pos
        if size < header or pos + size > end:
            break
        yield typ, pos, pos + header, pos + size
        pos += size


def _find(data, start, end, typ):
    for t, b, p, e in _boxes(data, start, end):
        if t == typ:
            return b, p, e
    return None


def _box(typ, payload):
    return struct.pack(">I4s", 8 + len(payload), typ) + payload


def _full(typ, version, flags, payload):
    return _box(typ, struct.pack(">I", (version << 24) | flags) + payload)


def _set_duration(payload, kind, duration):
    """Patch the duration field of an mvhd / tkhd / mdhd payload."""
    p = bytearray(payload)
    v = p[0]
    if kind in (b"mvhd", b"mdhd"):
        off = 4 + (16 if v == 1 else 8) + 4  # after version/flags, creation+modification, timescale
    else:  # tkhd: creation, modification, track_ID, reserved
        off = 4 + (16 if v == 1 else 8) + 8
    if v == 1:
        p[off:off + 8] = struct.pack(">Q", duration)
    else:
        p[off:off + 4] = struct.pack(">I", min(duration, 0xFFFFFFFF))
    return bytes(p)


def _timescale(payload):
    v = payload[0]
    off = 4 + (16 if v == 1 else 8)
    return struct.unpack(">I", payload[off:off + 4])[0]


def defragment(path):
    with open(path, "rb") as f:
        data = f.read()
    top = list(_boxes(data))
    moov = next(((b, p, e) for t, b, p, e in top if t == b"moov"), None)
    if not moov or not _find(data, moov[1], moov[2], b"mvex"):
        return False  # already a normal MP4
    # A plain audio-file brand (DASH files say "dash", which some players treat specially).
    ftyp = _box(b"ftyp", b"M4A \x00\x00\x02\x00M4A mp42isom")

    traks = [(b, p, e) for t, b, p, e in _boxes(data, moov[1], moov[2]) if t == b"trak"]
    if len(traks) != 1:
        return False  # only plain single-track audio is handled
    trak = traks[0]
    mvex = _find(data, moov[1], moov[2], b"mvex")
    trex = _find(data, mvex[1], mvex[2], b"trex")
    d_dur = d_size = 0
    if trex:
        _, _, _, d_dur, d_size, _ = struct.unpack(">IIIIII", data[trex[1]:trex[1] + 24])

    # Collect every sample: (duration, size, absolute offset).
    samples = []
    for t, mb, mp, me in top:
        if t != b"moof":
            continue
        for tt, tb, tp, te in _boxes(data, mp, me):
            if tt != b"traf":
                continue
            tfhd = _find(data, tp, te, b"tfhd")
            vf = struct.unpack(">I", data[tfhd[1]:tfhd[1] + 4])[0]
            flags = vf & 0xFFFFFF
            q = tfhd[1] + 8  # version/flags + track_ID
            base = mb
            dur, size = d_dur, d_size
            if flags & 0x1:
                base = struct.unpack(">Q", data[q:q + 8])[0]
                q += 8
            if flags & 0x2:
                q += 4
            if flags & 0x8:
                dur = struct.unpack(">I", data[q:q + 4])[0]
                q += 4
            if flags & 0x10:
                size = struct.unpack(">I", data[q:q + 4])[0]
                q += 4
            for rt, rb, rp, re in _boxes(data, tp, te):
                if rt != b"trun":
                    continue
                vf = struct.unpack(">I", data[rp:rp + 4])[0]
                rflags = vf & 0xFFFFFF
                count = struct.unpack(">I", data[rp + 4:rp + 8])[0]
                q = rp + 8
                offset = base
                if rflags & 0x1:
                    offset = base + struct.unpack(">i", data[q:q + 4])[0]
                    q += 4
                if rflags & 0x4:
                    q += 4
                for _ in range(count):
                    sd, ss = dur, size
                    if rflags & 0x100:
                        sd = struct.unpack(">I", data[q:q + 4])[0]
                        q += 4
                    if rflags & 0x200:
                        ss = struct.unpack(">I", data[q:q + 4])[0]
                        q += 4
                    if rflags & 0x400:
                        q += 4
                    if rflags & 0x800:
                        q += 4
                    samples.append((sd, ss, offset))
                    offset += ss
    if not samples:
        return False

    media = b"".join(data[o:o + s] for _, s, o in samples)
    total = sum(d for d, _, _ in samples)

    mvhd = _find(data, moov[1], moov[2], b"mvhd")
    mvhd_payload = data[mvhd[1]:mvhd[2]]
    mdia = _find(data, trak[1], trak[2], b"mdia")
    mdhd = _find(data, mdia[1], mdia[2], b"mdhd")
    mdhd_payload = data[mdhd[1]:mdhd[2]]
    media_ts = _timescale(mdhd_payload) or 1
    movie_ts = _timescale(mvhd_payload) or media_ts
    movie_total = total * movie_ts // media_ts

    minf = _find(data, mdia[1], mdia[2], b"minf")
    stbl = _find(data, minf[1], minf[2], b"stbl")
    stsd = _find(data, stbl[1], stbl[2], b"stsd")

    # Sample table: durations (run-length), sizes, one chunk holding everything.
    runs = []
    for d, _, _ in samples:
        if runs and runs[-1][1] == d:
            runs[-1][0] += 1
        else:
            runs.append([1, d])
    stts = _full(b"stts", 0, 0, struct.pack(">I", len(runs)) + b"".join(struct.pack(">II", c, d) for c, d in runs))
    stsc = _full(b"stsc", 0, 0, struct.pack(">IIII", 1, 1, len(samples), 1))
    stsz = _full(b"stsz", 0, 0, struct.pack(">II", 0, len(samples)) + b"".join(struct.pack(">I", s) for _, s, _ in samples))

    def build(chunk_offset):
        stco = _full(b"stco", 0, 0, struct.pack(">II", 1, chunk_offset))
        new_stbl = _box(b"stbl", data[stsd[0]:stsd[2]] + stts + stsc + stsz + stco)
        minf_kids = b"".join(new_stbl if t == b"stbl" else data[b:e] for t, b, p, e in _boxes(data, minf[1], minf[2]))
        mdia_kids = b""
        for t, b, p, e in _boxes(data, mdia[1], mdia[2]):
            if t == b"mdhd":
                mdia_kids += _box(b"mdhd", _set_duration(mdhd_payload, b"mdhd", total))
            elif t == b"minf":
                mdia_kids += _box(b"minf", minf_kids)
            else:
                mdia_kids += data[b:e]
        trak_kids = b""
        for t, b, p, e in _boxes(data, trak[1], trak[2]):
            if t == b"tkhd":
                trak_kids += _box(b"tkhd", _set_duration(data[p:e], b"tkhd", movie_total))
            elif t == b"mdia":
                trak_kids += _box(b"mdia", mdia_kids)
            elif t == b"edts":
                continue  # edit lists from the stream no longer apply
            else:
                trak_kids += data[b:e]
        moov_kids = b""
        for t, b, p, e in _boxes(data, moov[1], moov[2]):
            if t == b"mvhd":
                moov_kids += _box(b"mvhd", _set_duration(mvhd_payload, b"mvhd", movie_total))
            elif t == b"trak":
                moov_kids += _box(b"trak", trak_kids)
            elif t == b"mvex":
                continue
            else:
                moov_kids += data[b:e]
        return _box(b"moov", moov_kids)

    # Two passes: the chunk offset depends on the moov size, which doesn't change.
    moov_box = build(0)
    mdat_header = 8 if len(media) + 8 <= 0xFFFFFFFF else 16
    moov_box = build(len(ftyp) + len(moov_box) + mdat_header)
    if mdat_header == 8:
        mdat = struct.pack(">I4s", 8 + len(media), b"mdat")
    else:
        mdat = struct.pack(">I4sQ", 1, b"mdat", 16 + len(media))

    tmp = path + ".defrag"
    with open(tmp, "wb") as f:
        f.write(ftyp)
        f.write(moov_box)
        f.write(mdat)
        f.write(media)
    os.replace(tmp, path)
    return True


# ---------------------------------------------------------------------------
# Raw AAC (ADTS) -> normal M4A
# ---------------------------------------------------------------------------
# YouTube's streamed audio (HLS) arrives as raw AAC frames with an ID3 tag in
# front of every piece. iPhone and Android can't seek or tag that, so the
# frames are put into a plain MP4 with one sample table.
_RATES = (96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350)


def _skip_id3(data, pos):
    while data[pos:pos + 3] == b"ID3" and pos + 10 <= len(data):
        a, b, c, d = data[pos + 6:pos + 10]
        pos += 10 + ((a & 127) << 21 | (b & 127) << 14 | (c & 127) << 7 | (d & 127))
    return pos


def _is_adts(data, pos):
    # Sync word 0xFFF and layer 0; MP3 has the same sync but never layer 0.
    return pos + 7 <= len(data) and data[pos] == 0xFF and data[pos + 1] & 0xF6 == 0xF0


def adts_to_m4a(path):
    """Convert a raw AAC file. Returns the new .m4a path, or None if it isn't raw AAC."""
    with open(path, "rb") as f:
        head = f.read(64 * 1024)
        if not _is_adts(head, _skip_id3(head, 0)):
            return None
        data = head + f.read()

    frames, config, pos = [], None, 0
    while True:
        pos = _skip_id3(data, pos)
        if pos + 7 > len(data):
            break
        if not _is_adts(data, pos):
            raise ValueError("Damaged AAC stream")
        b1, b2, b3, b4, b5 = data[pos + 1:pos + 6]
        this = (b2 >> 6, b2 >> 2 & 15, (b2 & 1) << 2 | b3 >> 6)  # profile, rate index, channels
        if config is None:
            config = this
        elif this != config:
            raise ValueError("AAC format changes inside the song")
        header = 7 if b1 & 1 else 9
        size = (b3 & 3) << 11 | b4 << 3 | b5 >> 5
        if size <= header or data[pos + 6] & 3:
            raise ValueError("Unsupported AAC frame")
        if pos + size > len(data):
            break  # cut-off last frame
        frames.append(data[pos + header:pos + size])
        pos += size
    profile, rate_i, channels = config or (0, 15, 0)
    if not frames or rate_i >= len(_RATES) or not channels:
        raise ValueError("Unsupported AAC stream")

    rate, media, count = _RATES[rate_i], b"".join(frames), len(frames)
    total = count * 1024
    asc = struct.pack(">H", (profile + 1) << 11 | rate_i << 7 | channels << 3)

    def desc(tag, payload):
        return bytes((tag, len(payload))) + payload

    bitrate = len(media) * 8 * rate // total
    dec = desc(4, b"\x40\x15" + struct.pack(">I", max(map(len, frames)))[1:] + struct.pack(">II", bitrate, bitrate) + desc(5, asc))
    esds = _full(b"esds", 0, 0, desc(3, b"\0\0\0" + dec + desc(6, b"\x02")))
    mp4a = _box(b"mp4a", bytes(6) + struct.pack(">H", 1) + bytes(8) + struct.pack(">HHHHI", channels, 16, 0, 0, rate << 16) + esds)
    matrix = struct.pack(">9I", 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000)

    ftyp = _box(b"ftyp", b"M4A \x00\x00\x02\x00M4A mp42isom")

    def moov(offset):
        stbl = _box(b"stbl", _full(b"stsd", 0, 0, struct.pack(">I", 1) + mp4a)
                    + _full(b"stts", 0, 0, struct.pack(">III", 1, count, 1024))
                    + _full(b"stsc", 0, 0, struct.pack(">IIII", 1, 1, count, 1))
                    + _full(b"stsz", 0, 0, struct.pack(">II", 0, count) + b"".join(struct.pack(">I", len(x)) for x in frames))
                    + _full(b"stco", 0, 0, struct.pack(">II", 1, offset)))
        dinf = _box(b"dinf", _full(b"dref", 0, 0, struct.pack(">I", 1) + _full(b"url ", 0, 1, b"")))
        minf = _box(b"minf", _full(b"smhd", 0, 0, bytes(4)) + dinf + stbl)
        mdhd = _full(b"mdhd", 0, 0, struct.pack(">IIIIHH", 0, 0, rate, total, 0x55C4, 0))
        hdlr = _full(b"hdlr", 0, 0, bytes(4) + b"soun" + bytes(12) + b"SoundHandler\0")
        tkhd = _full(b"tkhd", 0, 7, struct.pack(">IIIII", 0, 0, 1, 0, total) + bytes(8)
                     + struct.pack(">HHHH", 0, 0, 0x100, 0) + matrix + bytes(8))
        mvhd = _full(b"mvhd", 0, 0, struct.pack(">IIII", 0, 0, rate, total) + struct.pack(">IH", 0x10000, 0x100)
                     + bytes(10) + matrix + bytes(24) + struct.pack(">I", 2))
        return _box(b"moov", mvhd + _box(b"trak", tkhd + _box(b"mdia", mdhd + hdlr + minf)))

    index = moov(len(ftyp) + len(moov(0)) + 8)
    out = os.path.splitext(path)[0] + ".m4a"
    tmp = out + ".conv"
    with open(tmp, "wb") as f:
        f.write(ftyp + index + struct.pack(">I4s", 8 + len(media), b"mdat"))
        f.write(media)
    os.replace(tmp, out)
    if os.path.abspath(out) != os.path.abspath(path):
        os.remove(path)
    return out
