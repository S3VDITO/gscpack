// ff.cpp - IW5 signed fastfile container (port of ff_pack.py).
#include "ff.hpp"
#include "sha256.hpp"
#include "vendor/miniz.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <stdexcept>

namespace ff {
namespace {

uint32_t rd32(const uint8_t* p) {
    return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) |
           (uint32_t(p[3]) << 24);
}

void wr32(uint8_t* p, uint32_t v) {
    p[0] = uint8_t(v);
    p[1] = uint8_t(v >> 8);
    p[2] = uint8_t(v >> 16);
    p[3] = uint8_t(v >> 24);
}

// zlib-wrapped inflate via miniz stream API (stock streams are zlib level 9,
// wbits 15 - see repo README), output grows as needed.
void inflate_zlib(const uint8_t* in, size_t in_len, bytes& out) {
    mz_stream s{};
    if (mz_inflateInit(&s) != MZ_OK)
        throw std::runtime_error("miniz inflateInit failed");
    out.clear();
    out.reserve(in_len * 4 + 1024);
    s.next_in = in;
    s.avail_in = mz_uint32(in_len);
    uint8_t tmp[65536];
    int st = MZ_OK;
    for (;;) {
        s.next_out = tmp;
        s.avail_out = sizeof(tmp);
        st = mz_inflate(&s, MZ_NO_FLUSH);
        out.insert(out.end(), tmp, tmp + (sizeof(tmp) - s.avail_out));
        if (st == MZ_STREAM_END) break;
        if (st == MZ_BUF_ERROR && s.avail_in == 0) {
            mz_inflateEnd(&s);
            throw std::runtime_error("zlib stream incomplete (eof=0)");
        }
        if (st != MZ_OK && st != MZ_BUF_ERROR) {
            mz_inflateEnd(&s);
            throw std::runtime_error("zlib inflate error " + std::to_string(st));
        }
    }
    mz_inflateEnd(&s);
}

} // namespace

bytes read_file(const std::string& path) {
    FILE* f = fopen(path.c_str(), "rb");
    if (!f) throw std::runtime_error("cannot open " + path);
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    bytes data;
    data.resize(size_t(n));
    size_t got = n ? fread(data.data(), 1, size_t(n), f) : 0;
    fclose(f);
    if (got != size_t(n)) throw std::runtime_error("short read on " + path);
    return data;
}

void write_file(const std::string& path, const bytes& data) {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) throw std::runtime_error("cannot create " + path);
    if (!data.empty()) fwrite(data.data(), 1, data.size(), f);
    fclose(f);
}

bytes load_pad_template(const std::string& exe_dir, bool* found) {
    // 1) next to the exe (dev layout), 2) %TEMP%\gscpack\ (extracted from
    // the embedded resource on single-file installs)
    const char* cands[] = {"pad_template.bin"};
    std::string tmpdir;
    {
        char tmp[MAX_PATH];
        GetTempPathA(MAX_PATH, tmp);
        tmpdir = std::string(tmp) + "gscpack";
    }
    for (const std::string dir : {exe_dir, tmpdir}) {
        for (const char* name : cands) {
            std::string p = dir + "/" + name;
            try {
                bytes t = read_file(p);
                if (found) *found = true;
                return t;
            } catch (...) {
            }
        }
    }
    // 3) extract embedded resource 103 (release builds)
    HRSRC h = FindResourceA(nullptr, MAKEINTRESOURCEA(103), RT_RCDATA);
    if (h) {
        HGLOBAL hg = LoadResource(nullptr, h);
        DWORD size = SizeofResource(nullptr, h);
        const void* data = hg ? LockResource(hg) : nullptr;
        if (hg && size && data) {
            CreateDirectoryA(tmpdir.c_str(), nullptr);
            std::string p = tmpdir + "/pad_template.bin";
            FILE* f = fopen(p.c_str(), "wb");
            if (f) {
                fwrite(data, 1, size, f);
                fclose(f);
                if (found) *found = true;
                return bytes((const uint8_t*)data,
                             (const uint8_t*)data + size);
            }
        }
    }
    if (found) *found = false;
    fprintf(stderr,
            "WARN: pad_template.bin not found, stream tail will be "
            "zero-filled\n");
    return {};
}

FF parse(const bytes& raw) {
    if (raw.size() < STREAM_OFF)
        throw std::runtime_error("file too small for an IW5 FF");
    if (memcmp(raw.data(), "IWff0100", 8) != 0)
        throw std::runtime_error("not a signed FF (magic is not IWff0100)");
    size_t n = raw.size();
    size_t tail = (n - STREAM_OFF) % CHUNK;
    if (tail)
        fprintf(stderr, "WARN: %zu trailing bytes after last chunk\n", tail);
    size_t nch = (n - STREAM_OFF) / CHUNK;
    size_t nauth = (nch + GROUP - 1) / GROUP;
    FF f;
    f.header.assign(raw.begin(), raw.begin() + HDR_LEN);
    f.s100.assign(raw.begin() + S100_OFF, raw.begin() + STREAM_OFF);
    for (size_t g = 0; g < nauth; g++) {
        Group gr;
        size_t base = STREAM_OFF + g * GROUP * CHUNK;
        gr.auth.assign(raw.begin() + long(base), raw.begin() + long(base + CHUNK));
        for (size_t i = 1; i < GROUP; i++) {
            size_t off = base + i * CHUNK;
            if (off + CHUNK <= n)
                gr.data.emplace_back(raw.begin() + long(off),
                                     raw.begin() + long(off + CHUNK));
        }
        f.groups.push_back(std::move(gr));
    }
    return f;
}

bytes stream_concat(const FF& f) {
    size_t total = 0;
    for (auto& g : f.groups) total += g.data.size() * CHUNK;
    bytes comp(total);
    size_t pos = 0;
    for (auto& g : f.groups)
        for (auto& c : g.data) {
            memcpy(comp.data() + pos, c.data(), c.size());
            pos += c.size();
        }
    return comp;
}

StreamSplit stream_split(const FF& f) {
    bytes comp = stream_concat(f);
    StreamSplit out;
    // The stream ends mid-buffer with static padding after it; inflate stops
    // stops at STREAM_END and the rest is the pad tail.
    mz_stream s{};
    if (mz_inflateInit(&s) != MZ_OK)
        throw std::runtime_error("miniz inflateInit failed");
    s.next_in = comp.data();
    s.avail_in = mz_uint32(comp.size());
    uint8_t tmp[65536];
    int st = MZ_OK;
    for (;;) {
        s.next_out = tmp;
        s.avail_out = sizeof(tmp);
        st = mz_inflate(&s, MZ_NO_FLUSH);
        out.zone.insert(out.zone.end(), tmp, tmp + (sizeof(tmp) - s.avail_out));
        if (st == MZ_STREAM_END) break;
        if (st != MZ_OK && st != MZ_BUF_ERROR) {
            mz_inflateEnd(&s);
            throw std::runtime_error("zlib inflate error " + std::to_string(st));
        }
        if (s.avail_in == 0) {
            mz_inflateEnd(&s);
            throw std::runtime_error("zlib stream incomplete (eof=0)");
        }
    }
    size_t consumed = s.total_in;
    mz_inflateEnd(&s);
    out.tail.assign(comp.begin() + long(consumed), comp.end());
    return out;
}

bool is_u100(const bytes& raw) {
    return raw.size() >= 8 && memcmp(raw.data(), "IWffu100", 8) == 0;
}

bytes rebuild_u100(const bytes& src_raw, const bytes& zone, int level) {
    if (!is_u100(src_raw))
        throw std::runtime_error("rebuild_u100: source is not IWffu100");
    mz_ulong bound = mz_compressBound(mz_ulong(zone.size())) + 64;
    bytes comp;
    comp.resize(size_t(bound));
    mz_ulong clen = bound;
    if (mz_compress2(comp.data(), &clen, zone.data(), mz_ulong(zone.size()),
                     level) != MZ_OK)
        throw std::runtime_error("u100 deflate failed");
    comp.resize(size_t(clen));
    bytes out(src_raw.begin(), src_raw.begin() + S100_OFF);  // 21-byte header
    out.insert(out.end(), comp.begin(), comp.end());
    return out;
}

bytes repack_exact(const FF& f) {
    size_t ngroups = f.groups.size();
    if (ngroups > MAX_TABLE_ENTRIES)
        throw std::runtime_error("too many auth chunks for s100 table");
    bytes out;
    out.reserve(STREAM_OFF + ngroups * GROUP * CHUNK);
    out.insert(out.end(), f.header.begin(), f.header.end());
    out.insert(out.end(), f.s100.begin(), f.s100.end());
    for (size_t g = 0; g < ngroups; g++) {
        // auth chunk: real entries recomputed, padding kept from source
        bytes auth = f.groups[g].auth;  // 0x2000
        for (size_t i = 0; i < f.groups[g].data.size(); i++) {
            bytes d = sha256(f.groups[g].data[i].data(),
                             f.groups[g].data[i].size());
            memcpy(auth.data() + i * 32, d.data(), 32);
        }
        out.insert(out.end(), auth.begin(), auth.end());
        for (auto& c : f.groups[g].data)
            out.insert(out.end(), c.begin(), c.end());
    }
    // s100 table: sha256 of each auth chunk
    bytes s100 = f.s100;
    for (size_t g = 0; g < ngroups; g++) {
        bytes d = sha256(f.groups[g].auth.data(), f.groups[g].auth.size());
        memcpy(s100.data() + TABLE_AT + g * 32, d.data(), 32);
    }
    memcpy(out.data() + S100_OFF, s100.data(), s100.size());
    return out;
}

bytes rebuild(const FF& src, const bytes& zone, int level,
              const bytes& pad_template, bool* pad_warn) {
    if (pad_warn) *pad_warn = false;
    // deflate the zone (raw, wbits -15? NO - stock stream is zlib-wrapped)
    mz_ulong bound = mz_compressBound(mz_ulong(zone.size())) + 64;
    bytes comp;
    comp.resize(size_t(bound));
    mz_ulong clen = bound;
    int st = mz_compress2(comp.data(), &clen, zone.data(),
                          mz_ulong(zone.size()), level);
    if (st != MZ_OK) throw std::runtime_error("deflate failed");
    comp.resize(size_t(clen));

    // pad the tail to a chunk multiple with the static template
    size_t padlen = (CHUNK - (comp.size() % CHUNK)) % CHUNK;
    bytes padded;
    padded.reserve(comp.size() + padlen);
    padded.insert(padded.end(), comp.begin(), comp.end());
    if (padlen) {
        if (padlen <= pad_template.size()) {
            padded.insert(padded.end(), pad_template.begin(),
                          pad_template.begin() + long(padlen));
        } else {
            // pad longer than the template: keep filling cyclically from the
            // template instead of zero-filling. The engine does not like a
            // zeroed stream tail (verified: zero tail = crash at load,
            // template tail = loads fine).
            padded.insert(padded.end(), pad_template.begin(),
                          pad_template.end());
            size_t done = pad_template.size();
            while (done < padlen) {
                size_t take = std::min(pad_template.size(), padlen - done);
                padded.insert(padded.end(), pad_template.begin(),
                              pad_template.begin() + long(take));
                done += take;
            }
            padded.resize(comp.size() + padlen);
            fprintf(stderr,
                    "NOTE: pad %zu > template %zu, tail filled from template "
                    "(cyclic)\n",
                    padlen, pad_template.size());
        }
    }
    comp = std::move(padded);

    size_t nch = comp.size() / CHUNK;
    size_t ng = (nch + 255) / 256;
    if (ng > MAX_TABLE_ENTRIES)
        throw std::runtime_error("too many auth chunks for s100 table");

    bytes out;
    out.reserve(STREAM_OFF + ng * GROUP * CHUNK);
    out.insert(out.end(), src.header.begin(), src.header.end());
    out.insert(out.end(), src.s100.begin(), src.s100.end());

    size_t pos = 0;
    for (size_t g = 0; g < ng; g++) {
        size_t take = std::min(size_t(256), nch - g * 256) * CHUNK;
        bytes auth(CHUNK, 0);
        for (size_t i = 0; i * CHUNK < take; i++) {
            bytes d = sha256(comp.data() + pos + i * CHUNK, CHUNK);
            memcpy(auth.data() + i * 32, d.data(), 32);
        }
        // padding policy (parity with Python): keep source auth-chunk padding
        // only where the layout still matches the source FF
        bool is_last = (g == ng - 1);
        bool have_src = g < src.groups.size();
        size_t src_n = have_src ? src.groups[g].data.size() : 0;
        size_t this_n = take / CHUNK;
        bool keep = have_src && (!is_last || this_n == src_n);
        if (keep && src.groups[g].auth.size() == CHUNK) {
            size_t n_keep = this_n;
            for (size_t i = n_keep; i < 256; i++)
                memcpy(auth.data() + i * 32,
                       src.groups[g].auth.data() + i * 32, 32);
        }
        out.insert(out.end(), auth.begin(), auth.end());
        out.insert(out.end(), comp.begin() + long(pos),
                   comp.begin() + long(pos + take));
        pos += take;
    }
    // s100 table
    bytes s100 = src.s100;
    for (size_t g = 0; g < ng; g++) {
        size_t off = STREAM_OFF + g * GROUP * CHUNK;
        bytes d = sha256(out.data() + off, CHUNK);
        memcpy(s100.data() + TABLE_AT + g * 32, d.data(), 32);
    }
    memcpy(out.data() + S100_OFF, s100.data(), s100.size());
    return out;
}

} // namespace ff
