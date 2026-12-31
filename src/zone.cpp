// zone.cpp - script asset scan + patch (port of ff_dump.py iter_scripts).
#include "zone.hpp"
#include "vendor/miniz.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <stdexcept>

namespace ff {
namespace {

constexpr size_t WIN = size_t(8) << 20;   // bounded decompress window
constexpr size_t CAP = size_t(16) << 20;  // max uncompressed stack

bool is_zlib(const uint8_t* d, size_t i) {
    return d[i] == 0x78 && ((d[i] * 256 + d[i + 1]) % 31) == 0;
}

// Decompress a zlib-wrapped stream from d, growing the output buffer as
// needed (never more than CAP bytes). Growable = fast on garbage candidates:
// no big preallocation/memset per 0x78 hit. Returns false if the stream does
// not complete within CAP or input is not a valid zlib stream.
bool inflate_window(const uint8_t* d, size_t avail_in, bytes& out,
                    size_t& consumed) {
    mz_stream s{};
    if (mz_inflateInit(&s) != MZ_OK) return false;
    out.resize(std::min<size_t>(262144, CAP));
    s.next_in = d;
    s.avail_in = mz_uint32(avail_in);
    int st = MZ_OK;
    for (;;) {
        s.next_out = out.data() + s.total_out;
        s.avail_out = mz_uint32(out.size() - size_t(s.total_out));
        st = mz_inflate(&s, MZ_FINISH);
        if (st == MZ_STREAM_END) break;
        if (st == MZ_BUF_ERROR) {
            if (out.size() >= CAP) break;
            size_t next = std::min<size_t>(out.size() * 2, CAP);
            out.resize(next);
            continue;
        }
        break;  // data error / other: reject candidate
    }
    consumed = s.total_in;
    size_t prod = s.total_out;
    mz_inflateEnd(&s);
    if (st != MZ_STREAM_END) return false;
    if (prod == 0 || prod > CAP) return false;
    out.resize(prod);
    return true;
}

bool is_digit(uint8_t c) { return c >= '0' && c <= '9'; }
bool is_printable(uint8_t c) { return c >= 32 && c < 127; }

} // namespace

std::vector<ScriptAsset> scan_scripts(const bytes& zone) {
    std::vector<ScriptAsset> out;
    size_t n = zone.size();
    const uint8_t* d = zone.data();
    size_t i = 0;
    auto find = [&](size_t from) -> size_t {
        const void* hit;
        size_t k = from;
        while (k + 2 < n &&
               (hit = memchr(d + k, 0x78, n - 2 - k)) != nullptr) {
            size_t pos = (const uint8_t*)hit - d;
            if (is_zlib(d, pos)) return pos;
            k = pos + 1;
        }
        return size_t(-1);
    };
    i = find(0);
    while (i != size_t(-1) && i < n - 2) {
        bytes stack;
        size_t used = 0;
        if (!inflate_window(d + i, std::min(WIN, n - i), stack, used)) {
            i = find(i + 1);
            continue;
        }
        if (!(used > 0 && used <= WIN && stack.size() <= CAP)) {
            i = find(i + 1);
            continue;
        }
        size_t P = i;
        ScriptAsset a{};  // value-init: POD fields would otherwise be garbage
        // variant A: [...][-1][-1][name\0][zlib]
        if (P >= 30 && d[P - 1] == 0) {
            size_t m = P - 1;
            while (m > 0 && is_printable(d[m - 1])) m--;
            size_t L = (P - 1) - m;
            if (L >= 3 && L <= 64) {
                size_t ff_at = P - 9 - L;
                if (ff_at >= 12) {
                    const uint8_t* q = d + ff_at;
                    bool ff8 = true;
                    for (int k = 0; k < 8; k++)
                        if (q[k] != 0xFF) { ff8 = false; break; }
                    if (ff8) {
                        uint32_t cs = uint32_t(d[ff_at - 12]) |
                                      (uint32_t(d[ff_at - 11]) << 8) |
                                      (uint32_t(d[ff_at - 10]) << 16) |
                                      (uint32_t(d[ff_at - 9]) << 24);
                        uint32_t us = uint32_t(d[ff_at - 8]) |
                                      (uint32_t(d[ff_at - 7]) << 8) |
                                      (uint32_t(d[ff_at - 6]) << 16) |
                                      (uint32_t(d[ff_at - 5]) << 24);
                        uint32_t cl = uint32_t(d[ff_at - 4]) |
                                      (uint32_t(d[ff_at - 3]) << 8) |
                                      (uint32_t(d[ff_at - 2]) << 16) |
                                      (uint32_t(d[ff_at - 1]) << 24);
                        if (cs == used && us == stack.size()) {
                            a.named = true;
                            a.pos = ff_at - 12;
                            a.name.assign(reinterpret_cast<const char*>(d) + m,
                                          L);
                            a.csize = cs;
                            a.usize = us;
                            a.codelen = cl;
                        }
                    }
                }
            }
        }
        // variant B: [slid][csize][usize][codelen][-1][-1][zlib]
        if (!a.named && P >= 28) {
            const uint8_t* q = d + P - 8;
            bool ff8 = true;
            for (int k = 0; k < 8; k++)
                if (q[k] != 0xFF) { ff8 = false; break; }
            if (ff8) {
                size_t b0 = P - 28;
                uint32_t slid = uint32_t(d[b0]) | (uint32_t(d[b0 + 1]) << 8) |
                                (uint32_t(d[b0 + 2]) << 16) |
                                (uint32_t(d[b0 + 3]) << 24);
                uint32_t cs = uint32_t(d[b0 + 4]) | (uint32_t(d[b0 + 5]) << 8) |
                              (uint32_t(d[b0 + 6]) << 16) |
                              (uint32_t(d[b0 + 7]) << 24);
                uint32_t us = uint32_t(d[b0 + 8]) | (uint32_t(d[b0 + 9]) << 8) |
                              (uint32_t(d[b0 + 10]) << 16) |
                              (uint32_t(d[b0 + 11]) << 24);
                uint32_t cl = uint32_t(d[b0 + 12]) |
                              (uint32_t(d[b0 + 13]) << 8) |
                              (uint32_t(d[b0 + 14]) << 16) |
                              (uint32_t(d[b0 + 15]) << 24);
                if (cs == used && us == stack.size() && slid != 0xFFFFFFFFu) {
                    a.named = false;
                    a.pos = b0;
                    char buf[16];
                    snprintf(buf, sizeof(buf), "sl_%08X", slid);
                    a.name = buf;
                    a.slid = slid;
                    a.csize = cs;
                    a.usize = us;
                    a.codelen = cl;
                }
            }
        }
        if (a.named || a.slid || !a.name.empty()) {
            bytes code;
            if (a.codelen) {
                size_t cd = P + used;
                if (cd + a.codelen <= n)
                    code.assign(d + cd, d + cd + a.codelen);
                else
                    a.codelen = 0;  // truncated (parity with Python)
            }
            a.data_off = P;
            a.total = (P - a.pos) + used + a.codelen;
            a.stack = std::move(stack);
            a.code = std::move(code);
            out.push_back(std::move(a));
            i += used;
            continue;
        }
        i = find(i + 1);
    }
    return out;
}

GscBin parse_gscbin(const bytes& raw) {
    GscBin g;
    size_t z = 0;
    while (z < raw.size() && raw[z]) z++;
    if (z >= raw.size())
        throw std::runtime_error("gscbin: missing name terminator");
    g.name.assign(reinterpret_cast<const char*>(raw.data()), z);
    if (raw.size() < z + 13)
        throw std::runtime_error("gscbin: truncated header");
    const uint8_t* q = raw.data() + z + 1;
    g.csize = uint32_t(q[0]) | (uint32_t(q[1]) << 8) | (uint32_t(q[2]) << 16) |
              (uint32_t(q[3]) << 24);
    g.usize = uint32_t(q[4]) | (uint32_t(q[5]) << 8) | (uint32_t(q[6]) << 16) |
              (uint32_t(q[7]) << 24);
    g.codelen = uint32_t(q[8]) | (uint32_t(q[9]) << 8) |
                (uint32_t(q[10]) << 16) | (uint32_t(q[11]) << 24);
    size_t off = z + 13;
    if (off + g.csize + g.codelen != raw.size())
        throw std::runtime_error("gscbin: size mismatch");
    g.comp_stack.assign(raw.begin() + long(off),
                        raw.begin() + long(off + g.csize));
    g.code.assign(raw.begin() + long(off + g.csize), raw.end());
    return g;
}

bytes write_gscbin(const GscBin& g) {
    bytes out;
    out.reserve(g.name.size() + 1 + 12 + g.comp_stack.size() + g.code.size());
    out.insert(out.end(), g.name.begin(), g.name.end());
    out.push_back(0);
    uint32_t f[3] = {g.csize, g.usize, g.codelen};
    for (int i = 0; i < 3; i++) {
        out.push_back(uint8_t(f[i]));
        out.push_back(uint8_t(f[i] >> 8));
        out.push_back(uint8_t(f[i] >> 16));
        out.push_back(uint8_t(f[i] >> 24));
    }
    out.insert(out.end(), g.comp_stack.begin(), g.comp_stack.end());
    out.insert(out.end(), g.code.begin(), g.code.end());
    return out;
}

long patch_asset(bytes& zone, const ScriptAsset& at, uint32_t cs, uint32_t us,
                 uint32_t cl, const uint8_t* comp_stack, const uint8_t* code,
                 bool allow_shift) {
    size_t header_len = at.data_off - at.pos;
    size_t old_total = at.total;
    size_t new_total = header_len + cs + cl;
    if (at.pos + old_total > zone.size())
        throw std::runtime_error("asset region out of bounds");

    // rebuild the asset: original header (name/slid verbatim) + new sizes/data
    bytes blob(new_total);
    memcpy(blob.data(), zone.data() + at.pos, header_len);
    uint8_t* sz = blob.data() + (at.named ? 0 : 4);
    sz[0] = uint8_t(cs); sz[1] = uint8_t(cs >> 8);
    sz[2] = uint8_t(cs >> 16); sz[3] = uint8_t(cs >> 24);
    sz[4] = uint8_t(us); sz[5] = uint8_t(us >> 8);
    sz[6] = uint8_t(us >> 16); sz[7] = uint8_t(us >> 24);
    sz[8] = uint8_t(cl); sz[9] = uint8_t(cl >> 8);
    sz[10] = uint8_t(cl >> 16); sz[11] = uint8_t(cl >> 24);
    memcpy(blob.data() + header_len, comp_stack, cs);
    memcpy(blob.data() + header_len + cs, code, cl);

    long delta = long(new_total) - long(old_total);
    if (delta <= 0) {
        memcpy(zone.data() + at.pos, blob.data(), new_total);
        if (delta < 0)
            memset(zone.data() + at.pos + new_total, 0, size_t(-delta));
        return delta;
    }
    if (!allow_shift)
        throw std::runtime_error(
            "new asset is " + std::to_string(delta) +
            " bytes bigger than the stock one and shifting is disabled");
    // grow the zone, move the tail after the old region, then overwrite
    size_t tail_at = at.pos + old_total;
    zone.insert(zone.begin() + long(tail_at), size_t(delta), 0);
    memcpy(zone.data() + at.pos, blob.data(), new_total);
    fix_zone_header(zone, delta);
    return delta;
}

void fix_zone_header(bytes& zone, long delta) {
    if (delta <= 0 || zone.size() < 0x2c) return;
    auto add = [&](size_t off, long d) {
        uint32_t v = uint32_t(zone[off]) | (uint32_t(zone[off + 1]) << 8) |
                     (uint32_t(zone[off + 2]) << 16) | (uint32_t(zone[off + 3]) << 24);
        v = uint32_t(long(v) + d);
        zone[off] = uint8_t(v); zone[off + 1] = uint8_t(v >> 8);
        zone[off + 2] = uint8_t(v >> 16); zone[off + 3] = uint8_t(v >> 24);
    };
    add(0x00, delta);
    add(0x28, delta);
}

void append_asset(bytes& zone, const std::string& name, const GscBin& g) {
    auto assets = scan_scripts(zone);
    size_t end = 0;
    for (auto& a : assets) {
        size_t e2 = a.pos + a.total;
        if (e2 > end) end = e2;
    }
    if (end == 0 || end > zone.size())
        throw std::runtime_error("append_asset: no script assets found");

    bytes blob;
    auto u32 = [&](uint32_t v) {
        blob.push_back(uint8_t(v & 0xFF));
        blob.push_back(uint8_t((v >> 8) & 0xFF));
        blob.push_back(uint8_t((v >> 16) & 0xFF));
        blob.push_back(uint8_t((v >> 24) & 0xFF));
    };
    u32(g.csize);
    u32(g.usize);
    u32(g.codelen);
    for (int k = 0; k < 8; k++) blob.push_back(0xFF);
    for (char c : name) blob.push_back(uint8_t(c));
    blob.push_back(0);
    blob.insert(blob.end(), g.comp_stack.begin(), g.comp_stack.end());
    blob.insert(blob.end(), g.code.begin(), g.code.end());
    zone.insert(zone.begin() + long(end), blob.begin(), blob.end());
    fix_zone_header(zone, long(blob.size()));
}

std::string relpath_for_name(const std::string& name) {
    std::string p;
    for (char c : name) p += (c == '\\') ? '/' : c;
    while (!p.empty() && (p.front() == '/' || p.front() == ' ')) p.erase(p.begin());
    while (!p.empty() && (p.back() == '/' || p.back() == ' ')) p.pop_back();
    std::vector<std::string> parts;
    size_t start = 0;
    while (start <= p.size()) {
        size_t slash = p.find('/', start);
        std::string comp = p.substr(start, slash == std::string::npos
                                                ? std::string::npos
                                                : slash - start);
        std::string clean;
        for (char c : comp)
            clean += (isalnum((unsigned char)c) || c == '.' || c == '_' || c == '-')
                         ? c
                         : '_';
        if (!clean.empty() && clean != "." && clean != "..") parts.push_back(clean);
        if (slash == std::string::npos) break;
        start = slash + 1;
    }
    if (parts.empty()) parts.push_back("_unnamed");
    std::string leaf = parts.back();
    bool all_digits = !leaf.empty();
    for (char c : leaf) if (!is_digit((uint8_t)c)) all_digits = false;
    if (all_digits) parts.insert(parts.begin(), "_slots");
    std::string out;
    for (auto& s : parts) {
        if (!out.empty()) out += "/";
        out += s;
    }
    return out;
}

} // namespace ff
