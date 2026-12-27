// ff.hpp - IW5 (MW3 / TeknoMW3) signed fastfile container.
// Port of the verified Python logic (ff_pack.py) - see repo README for the
// binary layout: IWff0100 header, IWffs100 block with auth-hash table, groups
// of 257 x 0x2000 chunks (auth chunk + 256 data chunks, one zlib stream).
#pragma once
#include <cstdint>
#include <cstddef>
#include <vector>
#include <string>
#include "sha256.hpp"

namespace ff {

using bytes = std::vector<uint8_t>;

constexpr size_t CHUNK = 0x2000;
constexpr size_t GROUP = 257;
constexpr size_t HDR_LEN = 0x15;       // header bytes before s100 block
constexpr size_t S100_OFF = 0x15;      // s100 block offset
constexpr size_t STREAM_OFF = 0x2015;  // first chunk
constexpr size_t TABLE_AT = 0x0C + 324;  // auth-hash table offset in s100
constexpr size_t MAX_TABLE_ENTRIES = (CHUNK - TABLE_AT) / 32;  // 245

struct Group {
    bytes auth;                          // one 0x2000 chunk
    std::vector<bytes> data;             // up to 256 x 0x2000 chunks
};

struct FF {
    bytes header;                        // 0x15 bytes
    bytes s100;                          // 0x2000 bytes
    std::vector<Group> groups;
};

// unsigned container (e.g. common.ff): 21-byte header + one zlib stream
bool is_u100(const bytes& raw);
// rebuild an unsigned FF from a (possibly modified) zone: header verbatim +
// fresh zlib stream (level as passed). No auth/s100 tables exist in u100.
bytes rebuild_u100(const bytes& src_raw, const bytes& zone, int level);

struct StreamSplit {
    bytes zone;
    bytes tail;                          // unused data after the zlib stream
};

// Throws std::runtime_error on malformed input.
FF parse(const bytes& raw);
StreamSplit stream_split(const FF& f);
bytes stream_concat(const FF& f);

// Byte-exact reconstruction: data chunks verbatim, auth entries recomputed
// (source auth-chunk padding kept), s100 table recomputed.
bytes repack_exact(const FF& f);

// Full rebuild from a (possibly modified) zone. Uses miniz deflate (valid zlib
// stream; not bit-identical to stock zlib output, which the engine does not
// require - level-1 stock rebuilds were proven to load). Returns ff bytes.
// `pad_template` is the static stream-tail template (may be empty).
bytes rebuild(const FF& src, const bytes& zone, int level,
              const bytes& pad_template, bool* pad_warn);

// Load/save helpers.
bytes read_file(const std::string& path);
void write_file(const std::string& path, const bytes& data);
bytes load_pad_template(const std::string& exe_dir, bool* found);

} // namespace ff
