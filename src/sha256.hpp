// sha256.hpp - self-contained SHA-256 (FIPS 180-4), no external deps.
#pragma once
#include <cstdint>
#include <cstddef>
#include <vector>
#include <string>

namespace ff {

// Returns 32-byte digest.
std::vector<uint8_t> sha256(const uint8_t* data, size_t len);
inline std::vector<uint8_t> sha256(const std::vector<uint8_t>& v) {
    return sha256(v.data(), v.size());
}

} // namespace ff
