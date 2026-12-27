// main.cpp - gscpack: IW5 fastfile / GSC asset tool.
//
//   gscpack info    <ff>                          container info + hash verify
//   gscpack verify  <ff>                          hashes + byte-exact repack test
//   gscpack repack  <ff> [-o OUT]                 byte-exact repack (stock FFs)
//   gscpack unpack  <ff> [-o OUT.zone]            decompress zone
//   gscpack rebuild <src.ff> --zone Z [-o OUT] [--level 9]
//                                                 rebuild FF from (modified) zone
//   gscpack scan    <ff|zone>                     list script assets
//   gscpack extract <ff> -o DIR                   dump script assets (.gscbin)
//   gscpack patch   <src.ff> --gscbin G [--name N | --slot N] [-o OUT]
//                  [--level 9] [--no-shift]      inject one asset, rebuild FF
//   gscpack roundtrip <dumpdir> [--jobs 8] [--gsc-tool EXE]
//                                                 compile every dumped .gsc via
//                                                 gsc-tool, compare vs stock .gscbin
#include "ff.hpp"
#include "zone.hpp"
#include "pipeline.hpp"
#include "vendor/miniz.h"

#include <atomic>
#include <cstring>
#include <cstdlib>
#include <stdexcept>
#include <filesystem>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include <cstdio>
#include <iostream>
#include <windows.h>

namespace fs = std::filesystem;
using namespace ff;

static std::string exe_dir() {
    char buf[1024];
    DWORD n = GetModuleFileNameA(nullptr, buf, sizeof(buf));
    std::string p(buf, n);
    size_t s = p.find_last_of("/\\");
    return s == std::string::npos ? "." : p.substr(0, s);
}

static std::string hex8(uint32_t v) {
    char b[9];
    snprintf(b, sizeof(b), "%08X", v);
    return b;
}

static bytes zone_from_file(const std::string& path, bool* was_signed,
                            FF* ff_out) {
    bytes raw = read_file(path);
    if (raw.size() >= 8 && memcmp(raw.data(), "IWffu100", 8) == 0) {
        // unsigned: single zlib stream at 0x15
        mz_stream s{};
        if (mz_inflateInit(&s) != MZ_OK)
            throw std::runtime_error("inflateInit failed");
        bytes out;
        s.next_in = raw.data() + S100_OFF;
        s.avail_in = mz_uint32(raw.size() - S100_OFF);
        uint8_t tmp[65536];
        for (;;) {
            s.next_out = tmp;
            s.avail_out = sizeof(tmp);
            int st = mz_inflate(&s, MZ_NO_FLUSH);
            out.insert(out.end(), tmp, tmp + (sizeof(tmp) - s.avail_out));
            if (st == MZ_STREAM_END) break;
            if (st != MZ_OK && st != MZ_BUF_ERROR) {
                mz_inflateEnd(&s);
                throw std::runtime_error("u100 inflate error");
            }
            if (s.avail_in == 0) break;
        }
        mz_inflateEnd(&s);
        if (was_signed) *was_signed = false;
        return out;
    }
    FF f = parse(raw);
    if (ff_out) *ff_out = f;
    if (was_signed) *was_signed = true;
    return stream_split(f).zone;
}

static int cmd_info(const std::string& path) {
    bytes raw = read_file(path);
    printf("file      : %s (%zu bytes)\n", path.c_str(), raw.size());
    if (raw.size() >= 8 && memcmp(raw.data(), "IWffu100", 8) == 0) {
        bytes z = zone_from_file(path, nullptr, nullptr);
        printf("magic     : IWffu100 (unsigned)\n");
        printf("zone      : %zu bytes (%.1f MB)\n", z.size(),
               double(z.size()) / 1048576.0);
        return 0;
    }
    FF f = parse(raw);
    printf("magic     : IWff0100  u32@8=%u\n",
           uint32_t(f.header[8]) | (uint32_t(f.header[9]) << 8) |
               (uint32_t(f.header[10]) << 16) | (uint32_t(f.header[11]) << 24));
    printf("preamble  : ");
    for (int i = 0x0C; i < 0x15; i++) printf("%02x", f.header[i]);
    printf("\n");
    size_t ndata = 0;
    for (auto& g : f.groups) ndata += g.data.size();
    printf("chunks    : %zu auth + %zu data, last group holds %zu data\n",
           f.groups.size(), ndata, f.groups.back().data.size());
    StreamSplit ss = stream_split(f);
    printf("zone      : %zu bytes (%.1f MB)\n", ss.zone.size(),
           double(ss.zone.size()) / 1048576.0);
    printf("stream pad: %zu bytes\n", ss.tail.size());
    int bad_a = 0, bad_t = 0;
    for (size_t g = 0; g < f.groups.size(); g++) {
        for (size_t i = 0; i < f.groups[g].data.size(); i++) {
            bytes d = sha256(f.groups[g].data[i]);
            if (memcmp(f.groups[g].auth.data() + i * 32, d.data(), 32) != 0)
                bad_a++;
        }
        bytes d = sha256(f.groups[g].auth);
        if (memcmp(f.s100.data() + TABLE_AT + g * 32, d.data(), 32) != 0)
            bad_t++;
    }
    printf("verify    : %d bad data-hash entries, %d bad s100 table entries\n",
           bad_a, bad_t);
    return (bad_a == 0 && bad_t == 0) ? 0 : 1;
}

static int cmd_verify(const std::string& path) {
    bytes raw = read_file(path);
    if (raw.size() >= 8 && memcmp(raw.data(), "IWffu100", 8) == 0) {
        printf("SKIP: unsigned FF (nothing to verify)\n");
        return 0;
    }
    FF f = parse(raw);
    bytes out = repack_exact(f);
    if (out == raw) {
        printf("EXACT: repack is byte-identical (%zu bytes)\n", raw.size());
        return 0;
    }
    size_t i = 0;
    while (i < out.size() && i < raw.size() && out[i] == raw[i]) i++;
    printf("DIFF: length %zu vs %zu, first mismatch @0x%zx\n", out.size(),
           raw.size(), i);
    return 1;
}

static int cmd_repack(const std::string& path, const std::string& outp) {
    bytes raw = read_file(path);
    FF f = parse(raw);
    bytes out = repack_exact(f);
    write_file(outp, out);
    bool ok = out == raw;
    printf("repacked %zu bytes -> %s (%s)\n", out.size(), outp.c_str(),
           ok ? "EXACT" : "DIFF");
    return ok ? 0 : 1;
}

static int cmd_unpack(const std::string& path, const std::string& outp) {
    bytes z = zone_from_file(path, nullptr, nullptr);
    write_file(outp, z);
    printf("zone %zu bytes -> %s\n", z.size(), outp.c_str());
    return 0;
}

static int cmd_rebuild(const std::string& src, const std::string& zonep,
                       const std::string& outp, int level) {
    bytes raw = read_file(src);
    FF f = parse(raw);
    bytes zone = read_file(zonep);
    bytes tpl = load_pad_template(exe_dir(), nullptr);
    bool warn = false;
    bytes out = rebuild(f, zone, level, tpl, &warn);
    write_file(outp, out);
    size_t ndata = 0;
    for (auto& g : f.groups) ndata += g.data.size();
    size_t nch = out.size() / CHUNK - f.groups.size() * 0;  // informational
    printf("rebuild : zone %zu bytes, zlib level %d\n", zone.size(), level);
    printf("out     : %zu bytes -> %s\n", out.size(), outp.c_str());
    printf("vs src  : %s\n",
           out == raw ? "BYTE-EXACT (zone was unmodified)"
                      : "differs (expected for a modified zone / non-stock deflate)");
    if (warn) printf("NOTE    : stream tail exceeded pad template\n");
    (void)nch;
    return 0;
}

static int cmd_scan(const std::string& path) {
    bytes zone = zone_from_file(path, nullptr, nullptr);
    auto assets = scan_scripts(zone);
    printf("zone %zu bytes, %zu script assets\n", zone.size(), assets.size());
    for (auto& a : assets) {
        printf("%-52s stack %6u/%6u code %6u  @0x%zx\n", a.name.c_str(),
               a.csize, a.usize, a.codelen, a.pos);
    }
    return 0;
}

static int cmd_extract(const std::string& path, const std::string& outdir) {
    bytes zone = zone_from_file(path, nullptr, nullptr);
    auto assets = scan_scripts(zone);
    printf("zone %zu bytes, %zu script assets\n", zone.size(), assets.size());
    fs::create_directories(outdir);
    int named = 0;
    for (auto& a : assets) {
        GscBin g;
        g.name = a.name;
        g.csize = a.csize;
        g.usize = a.usize;
        g.codelen = a.codelen;
        // recompress the stack (scan only keeps it decompressed)
        mz_ulong bound = mz_compressBound(mz_ulong(a.stack.size())) + 64;
        g.comp_stack.resize(size_t(bound));
        mz_ulong cs = bound;
        if (mz_compress2(g.comp_stack.data(), &cs, a.stack.data(),
                         mz_ulong(a.stack.size()), 9) != MZ_OK)
            throw std::runtime_error("stack recompress failed");
        g.comp_stack.resize(size_t(cs));
        g.csize = g.comp_stack.size() > 0xFFFFFFFFull
                      ? throw std::runtime_error("stack too big")
                      : uint32_t(g.comp_stack.size());
        g.code = a.code;
        std::string rel = relpath_for_name(a.name);
        if (rel.find('/') != std::string::npos) named++;
        fs::path p = fs::path(outdir) / (rel + ".gscbin");
        fs::create_directories(p.parent_path());
        write_file(p.string(), write_gscbin(g));
    }
    printf("written: %zu gscbin (%d named, %zu slots) -> %s\n", assets.size(),
           named, assets.size() - size_t(named), outdir.c_str());
    return 0;
}

static int cmd_patch(const std::string& src, const std::string& gscbinp,
                     const std::string& name, uint32_t slot, bool use_slot,
                     const std::string& outp, int level, bool allow_shift) {
    bytes raw = read_file(src);
    FF f = parse(raw);
    bytes zone = stream_split(f).zone;
    auto assets = scan_scripts(zone);
    printf("zone %zu bytes, %zu script assets\n", zone.size(), assets.size());

    bytes gb = read_file(gscbinp);
    GscBin mod = parse_gscbin(gb);
    printf("gscbin  : name=%s stack %u/%u code %u\n", mod.name.c_str(),
           mod.csize, mod.usize, mod.codelen);

    const ScriptAsset* at = nullptr;
    std::string want = name;
    for (auto& c : want) if (c == '\\') c = '/';
    if (use_slot) {
        for (auto& a : assets)
            if (!a.named && a.slid == slot) { at = &a; break; }
        if (!at) throw std::runtime_error("no slotted asset with SL id " + hex8(slot));
    } else {
        std::string key = want.empty() ? mod.name : want;
        for (auto& a : assets)
            if (a.named && a.name == key) { at = &a; break; }
        if (!at) throw std::runtime_error("asset not found in zone: " + key);
    }
    printf("target  : %s @0x%zx (old region %zu B)\n", at->name.c_str(),
           at->pos, at->total);
    if (at->named) printf("  stock : stack %u/%u code %u\n", at->csize,
                          at->usize, at->codelen);

    long delta = patch_asset(zone, *at, mod.csize, mod.usize, mod.codelen,
                             mod.comp_stack.data(), mod.code.data(), allow_shift);
    printf("patch   : %s (delta %+ld B)\n",
           delta <= 0 ? "in-place" : "shifted tail", delta);
    if (delta > 0)
        printf("NOTE    : zone grew - engine tolerance is proven by the live "
               "smoke test only\n");

    bytes tpl = load_pad_template(exe_dir(), nullptr);
    bool warn = false;
    bytes out = rebuild(f, zone, level, tpl, &warn);
    write_file(outp, out);
    printf("out     : %zu bytes -> %s\n", out.size(), outp.c_str());
    return 0;
}

// locate the vendored/embedded gsc-tool:
//   1) tools/gsc-tool/gsc-tool.exe next to gscpack.exe (dev layout)
//   2) %TEMP%\gscpack\gsc-tool.exe (extracted from the embedded resource)
//   3) extract resource 102 (RCDATA) to %TEMP%\gscpack\ and return that path
static std::string ensure_extracted_gsc_tool() {
    char tmp[MAX_PATH];
    GetTempPathA(MAX_PATH, tmp);
    std::string dir = std::string(tmp) + "gscpack";
    std::string target = dir + "\\gsc-tool.exe";
    DWORD a = GetFileAttributesA(target.c_str());
    if (a != INVALID_FILE_ATTRIBUTES) return target;
    HRSRC h = FindResourceA(nullptr, MAKEINTRESOURCEA(102), RT_RCDATA);
    if (!h) return "";
    HGLOBAL hg = LoadResource(nullptr, h);
    DWORD size = SizeofResource(nullptr, h);
    const void* data = hg ? LockResource(hg) : nullptr;
    if (!hg || !size || !data) return "";
    CreateDirectoryA(dir.c_str(), nullptr);
    FILE* f = fopen(target.c_str(), "wb");
    if (!f) return "";
    fwrite(data, 1, size, f);
    fclose(f);
    return target;
}

static std::string find_gsc_tool() {
    std::string base = exe_dir();
    for (const char* p : {"gsc-tool.exe", "tools/gsc-tool/gsc-tool.exe"}) {
        std::string cand = base + "/" + p;
        DWORD a = GetFileAttributesA(cand.c_str());
        if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY))
            return cand;
    }
    std::string ext = ensure_extracted_gsc_tool();
    if (!ext.empty()) return ext;
    return base + "/tools/gsc-tool/gsc-tool.exe";  // expected layout
}

// ============================ roundtrip ============================
// Compile every dumped .gsc with gsc-tool in an isolated temp dir and
// compare against the stock .gscbin:
//   OK-SAME   decompressed stack + code byte-identical
//   OK-SIZE   same csize/usize/codelen, bytes differ (gsc-tool zeroes the
//             operand-junk bytes the retail compiler leaves in the code)
//   OK-RESIZE sizes differ (semantics still fine - the linker reads lengths)
//   FAIL      gsc-tool could not compile the decompiled source
struct RtResult {
    std::string rel;
    int kind = 0;  // 0 fail 1 same 2 size 3 resize
    std::string msg;
};

static bool run_gsc_tool(const std::string& exe, const std::string& workdir,
                         const std::string& srcname, std::string& out_msg,
                         DWORD timeout_ms) {
    std::string cmd = "\"" + exe + "\" -m comp -g iw5 -s pc -i server " + srcname;
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    HANDLE rd = nullptr, wr = nullptr;
    if (!CreatePipe(&rd, &wr, &sa, 0)) return false;
    SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
    STARTUPINFOA si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    si.hStdOutput = wr;
    si.hStdError = wr;
    PROCESS_INFORMATION pi{};
    std::vector<char> cmdbuf(cmd.begin(), cmd.end());
    cmdbuf.push_back(0);
    BOOL ok = CreateProcessA(nullptr, cmdbuf.data(), nullptr, nullptr, TRUE,
                             CREATE_NO_WINDOW, nullptr, workdir.c_str(), &si,
                             &pi);
    CloseHandle(wr);  // keep only the child's write end
    if (!ok) {
        CloseHandle(rd);
        out_msg = "CreateProcess failed";
        return false;
    }
    DWORD w = WaitForSingleObject(pi.hProcess, timeout_ms);
    if (w == WAIT_TIMEOUT) {
        TerminateProcess(pi.hProcess, 1);
        WaitForSingleObject(pi.hProcess, 5000);
        out_msg = "timeout";
    }
    DWORD code = 1;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    char buf[4096];
    DWORD n = 0;
    while (ReadFile(rd, buf, sizeof(buf), &n, nullptr) && n) out_msg.append(buf, n);
    CloseHandle(rd);
    return code == 0;
}

static int cmd_roundtrip(const std::string& dump, int jobs,
                         const std::string& gsc_tool) {
    namespace fs2 = std::filesystem;
    std::vector<fs2::path> gsbins;
    for (auto& e : fs2::recursive_directory_iterator(dump))
        if (e.path().extension() == ".gscbin") gsbins.push_back(e.path());
    std::sort(gsbins.begin(), gsbins.end());
    printf("assets: %zu, jobs: %d\n", gsbins.size(), jobs);

    std::atomic<size_t> next{0}, done{0};
    std::atomic<int> n_same{0}, n_size{0}, n_resize{0}, n_fail{0}, n_skip{0};
    std::mutex mux;
    std::vector<RtResult> fails, resizes;
    DWORD timeout = 120000;

    auto worker = [&]() {
        char tmproot[MAX_PATH];
        GetTempPathA(MAX_PATH, tmproot);
        for (;;) {
            size_t i = next++;
            if (i >= gsbins.size()) return;
            fs2::path gsb = gsbins[i];
            fs2::path gsc = gsb;
            gsc.replace_extension(".gsc");
            std::string rel = fs2::relative(gsb, dump).string();
            RtResult r;
            r.rel = rel;
            if (!fs2::exists(gsc)) {
                r.kind = 4;
                r.msg = "no .gsc";
            } else {
                std::string wdir = std::string(tmproot) + "gscpack_rt_" +
                                   std::to_string(GetCurrentProcessId()) + "_" +
                                   std::to_string(i);
                fs2::create_directories(wdir);
                std::string srcname = "src" + std::to_string(i) + ".gsc";
                try {
                    fs2::copy_file(gsc, fs2::path(wdir) / srcname,
                                   fs2::copy_options::overwrite_existing);
                    GscBin stock = parse_gscbin(read_file(gsb.string()));
                    std::string msg;
                    bool ok = run_gsc_tool(gsc_tool, wdir, srcname, msg,
                                           timeout);
                    fs2::path outp = fs2::path(wdir) / "compiled" / "iw5" /
                                     (srcname.substr(0, srcname.size() - 4) +
                                      ".gscbin");
                    if (!ok || !fs2::exists(outp)) {
                        auto lines = [&](const std::string& s) {
                            size_t p = s.find_last_of("\n");
                            std::string t = p == std::string::npos ? s
                                                                   : s.substr(p + 1);
                            while (!t.empty() &&
                                   (t.back() == '\r' || t.back() == ' '))
                                t.pop_back();
                            return t;
                        };
                        r.msg = "rc!=0/missing: " + lines(msg);
                    } else {
                        GscBin mod = parse_gscbin(read_file(outp.string()));
                        bytes sstk;
                        {
                            mz_stream s{};
                            if (mz_inflateInit(&s) == MZ_OK) {
                                sstk.resize(stock.usize + 64);
                                s.next_in = stock.comp_stack.data();
                                s.avail_in = mz_uint32(stock.comp_stack.size());
                                s.next_out = sstk.data();
                                s.avail_out = mz_uint32(sstk.size());
                                mz_inflate(&s, MZ_FINISH);
                                sstk.resize(s.total_out);
                                mz_inflateEnd(&s);
                            }
                        }
                        bytes mstk;
                        {
                            mz_stream s{};
                            if (mz_inflateInit(&s) == MZ_OK) {
                                mstk.resize(mod.usize + 64);
                                s.next_in = mod.comp_stack.data();
                                s.avail_in = mz_uint32(mod.comp_stack.size());
                                s.next_out = mstk.data();
                                s.avail_out = mz_uint32(mstk.size());
                                mz_inflate(&s, MZ_FINISH);
                                mstk.resize(s.total_out);
                                mz_inflateEnd(&s);
                            }
                        }
                        if (mod.usize == stock.usize && mod.codelen == stock.codelen &&
                            mstk == sstk && mod.code == stock.code) {
                            r.kind = 1;
                        } else if (mod.usize == stock.usize &&
                                   mod.codelen == stock.codelen) {
                            r.kind = 2;
                        } else {
                            r.kind = 3;
                            r.msg = "stack " + std::to_string(stock.usize) + "->" +
                                    std::to_string(mod.usize) + " code " +
                                    std::to_string(stock.codelen) + "->" +
                                    std::to_string(mod.codelen);
                        }
                    }
                } catch (const std::exception& e) {
                    r.kind = 0;
                    r.msg = std::string("exception: ") + e.what();
                }
                std::error_code ec;
                fs2::remove_all(wdir, ec);  // best effort
            }
            if (r.kind == 1) n_same++;
            else if (r.kind == 2) n_size++;
            else if (r.kind == 3) {
                n_resize++;
                std::lock_guard<std::mutex> lk(mux);
                resizes.push_back(r);
            } else if (r.kind == 4) n_skip++;
            else {
                n_fail++;
                std::lock_guard<std::mutex> lk(mux);
                fails.push_back(r);
            }
            size_t d = ++done;
            if (d % 50 == 0) printf("  %zu/%zu\n", d, gsbins.size());
        }
    };
    std::vector<std::thread> pool;
    for (int t = 0; t < jobs; t++) pool.emplace_back(worker);
    for (auto& t : pool) t.join();

    printf("OK-SAME   %4d\nOK-SIZE   %4d\nOK-RESIZE %4d\nFAIL      %4d\nSKIP   %4d\n",
           int(n_same), int(n_size), int(n_resize), int(n_fail), int(n_skip));
    for (auto& r : resizes)
        printf("  RESIZE %-55s %s\n", r.rel.c_str(), r.msg.c_str());
    size_t show = fails.size() < 25 ? fails.size() : 25;
    for (size_t i = 0; i < show; i++)
        printf("  FAIL %-55s %s\n", fails[i].rel.c_str(),
               fails[i].msg.c_str());
    if (fails.size() > show)
        printf("  ... +%zu more\n", fails.size() - show);
    return n_fail > 0 ? 1 : 0;
}

static void usage() {
    fprintf(stderr, "%s", R"(gscpack - IW5 fastfile / GSC asset tool
commands:
  info    <ff>
  verify  <ff>
  repack  <ff> [-o OUT]
  unpack  <ff> [-o OUT.zone]
  rebuild <src.ff> --zone Z [-o OUT] [--level 9]
  scan    <ff|zone>
  extract <ff> -o DIR
  patch   <src.ff> --gscbin G [--name N | --slot N] [-o OUT] [--level 9] [--no-shift]
  roundtrip <dumpdir> [--jobs 8] [--gsc-tool EXE]
  dump    <ff...> -o DIR [--jobs 8] [--ref TREE] [--gsc-tool EXE]
                                                extract+decompile+name all
                                                script assets -> source tree
  build   DIR [--ff PATH] [--jobs 8] [--level 6]
          [--no-install] [--gsc-tool EXE]       compile changed .gsc, inject,
                                                rebuild FFs, auto-install
)");
}

int main(int argc, char** argv) {
    if (argc < 3) { usage(); return 2; }
    std::string cmd = argv[1];
    std::map<std::string, std::string> opt;
    std::vector<std::string> pos;
    for (int i = 2; i < argc; i++) {
        std::string a = argv[i];
        if (a.size() > 1 && a[0] == '-') {
            std::string key = (a.rfind("--", 0) == 0) ? a.substr(2) : a.substr(1);
            if (key == "no-shift" || key == "no-install") {
                opt[key] = "1";
                continue;
            }
            if (i + 1 >= argc) { fprintf(stderr, "missing value for --%s\n", key.c_str()); return 2; }
            opt[key] = argv[++i];
        } else {
            pos.push_back(a);
        }
    }
    std::string outp = opt.count("o") ? opt["o"] : "";
    try {
        if (cmd == "info" && pos.size() == 1) return cmd_info(pos[0]);
        if (cmd == "verify" && pos.size() == 1) return cmd_verify(pos[0]);
        if (cmd == "repack" && !pos.empty())
            return cmd_repack(pos[0],
                              outp.empty() ? pos[0] + ".repacked" : outp);
        if (cmd == "unpack" && !pos.empty())
            return cmd_unpack(pos[0],
                              outp.empty()
                                  ? pos[0].substr(0, pos[0].find_last_of('.')) + ".zone"
                                  : outp);
        if (cmd == "rebuild" && pos.size() == 1 && opt.count("zone"))
            return cmd_rebuild(pos[0], opt["zone"],
                               outp.empty() ? pos[0] + ".new.ff" : outp,
                               opt.count("level") ? atoi(opt["level"].c_str()) : 9);
        if (cmd == "scan" && pos.size() == 1) return cmd_scan(pos[0]);
        if (cmd == "extract" && pos.size() == 1 && opt.count("o"))
            return cmd_extract(pos[0], opt["o"]);
        if (cmd == "patch" && pos.size() == 1 && opt.count("gscbin"))
            return cmd_patch(
                pos[0], opt["gscbin"],
                opt.count("name") ? opt["name"] : "",
                opt.count("slot")
                    ? strtoul(opt["slot"].c_str(), nullptr, 16)
                    : 0,
                opt.count("slot") > 0,
                outp.empty() ? pos[0] + ".mod.ff" : outp,
                opt.count("level") ? atoi(opt["level"].c_str()) : 9,
                !opt.count("no-shift"));
        if (cmd == "roundtrip" && pos.size() == 1)
            return cmd_roundtrip(
                pos[0], opt.count("jobs") ? atoi(opt["jobs"].c_str()) : 8,
                opt.count("gsc-tool") ? opt["gsc-tool"] : find_gsc_tool());
        if (cmd == "dump" && !pos.empty() && opt.count("o"))
            return ff::cmd_dump(
                pos, opt["o"],
                opt.count("jobs") ? atoi(opt["jobs"].c_str()) : 8,
                opt.count("ref") ? opt["ref"] : "",
                opt.count("gsc-tool") ? opt["gsc-tool"] : "");
        if (cmd == "build" && pos.size() == 1)
            return ff::cmd_build(
                pos[0], opt.count("ff") ? opt["ff"] : "",
                opt.count("jobs") ? atoi(opt["jobs"].c_str()) : 8,
                opt.count("level") ? atoi(opt["level"].c_str()) : 6,
                opt.count("no-install") > 0,
                opt.count("gsc-tool") ? opt["gsc-tool"] : "");
    } catch (const std::exception& e) {
        fprintf(stderr, "ERROR: %s\n", e.what());
        return 1;
    }
    usage();
    return 2;
}
