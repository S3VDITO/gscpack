// zone.hpp - IW5 decompressed-zone script asset scan + in-place patch.
// Asset layouts in the decompressed zone (verified, see repo README):
//   named  : [csize][usize][codelen][-1][-1][name\0][zlib stack][bytecode]
//   slotted: [slid][csize][usize][codelen][-1][-1][zlib stack][bytecode]
#pragma once
#include <cstdint>
#include <cstddef>
#include <string>
#include <vector>
#include "ff.hpp"

namespace ff {

struct ScriptAsset {
    size_t pos = 0;      // offset of the asset header start in the zone
    size_t data_off = 0; // offset of the zlib-compressed stack
    size_t total = 0;    // full region size (header + compressed stack + code)
    bool named = false;  // variant A (canonical name) vs B (SL id)
    uint32_t slid = 0;   // variant B only
    std::string name;    // canonical name (A) or "sl_XXXXXXXX" (B)
    uint32_t csize = 0, usize = 0, codelen = 0;
    bytes stack;         // uncompressed stack
    bytes code;          // raw bytecode
};

// Scan the decompressed zone for every script asset (parity with ff_dump.py).
std::vector<ScriptAsset> scan_scripts(const bytes& zone);

// Parse a gsc-tool / dump gscbin: [name\0][csize][usize][codelen][zlib][code]
struct GscBin {
    std::string name;
    uint32_t csize, usize, codelen;
    bytes comp_stack;    // kept compressed - copied into the zone verbatim
    bytes code;
};
GscBin parse_gscbin(const bytes& raw);
bytes write_gscbin(const GscBin& g);

// Replace one asset's stack+code in the zone. The header (name/slid) is kept
// verbatim from the zone. If the new region is bigger than the old one, all
// bytes after the old region shift by the delta (requires the zone loader to
// tolerate cursor-relative raw data; falls under live smoke-test policy).
// Returns the applied size delta (<=0 means in-place, tail zero-padded).
long patch_asset(bytes& zone, const ScriptAsset& at, uint32_t cs, uint32_t us,
                 uint32_t cl, const uint8_t* comp_stack, const uint8_t* code,
                 bool allow_shift);

// Keep the XFileHeader consistent with a zone whose script block grew by
// delta bytes: [+0x00] total zone size and [+0x28] script block size. The
// engine commits [+0x28] bytes for the script area and writes past the
// committed pages otherwise (AV in memcpy during fastfile load, verified
// live: +2 KB growth crashes on stock header, any growth loads with it fixed).
void fix_zone_header(bytes& zone, long delta);

// Append a brand-new script asset at the end of the script area of the
// zone: [csize][usize][codelen][FF*8][name\0][zlib stack][code]. The engine
// registers script assets by walking the zone stream, so a fresh named
// record loads like any stock one.
void append_asset(bytes& zone, const std::string& name, const GscBin& g);

// File name -> sanitized relative path (parity with ff_dump.py).
std::string relpath_for_name(const std::string& name);

} // namespace ff
