// pipeline.cpp - dump/build modding pipeline (see pipeline.hpp).
//
// Manifest format (tree/gscpack.manifest, TSV):
//   F  <ff path as passed to dump>
//   A  named <zone-name>   <tree-rel w/o ext> <stock gscbin crc32>
//   A  slot  <slid hex>    <tree-rel w/o ext> <stock gscbin crc32>
//   S  <tree-rel w/o ext>  <.gsc content crc32 at last build/dump>
// 'S' lines drive the compile-only-what-changed logic in build.
#include "pipeline.hpp"
#include "ff.hpp"
#include "zone.hpp"
#include "vendor/miniz.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <regex>
#include <set>
#include <sstream>
#include <thread>
#include <windows.h>

namespace fs = std::filesystem;
using namespace ff;

namespace ff {

bool run_gsc_tool(const std::string& exe, const std::string& workdir,
                  const std::string& args, std::string& out_msg,
                  unsigned timeout_ms) {
    std::string cmd = "\"" + exe + "\" " + args;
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
    CloseHandle(wr);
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
    while (ReadFile(rd, buf, sizeof(buf), &n, nullptr) && n)
        out_msg.append(buf, n);
    CloseHandle(rd);
    return code == 0;
}

std::string find_gsc_tool() {
    // 1) vendored layout next to gscpack.exe (dev checkout / manual install)
    char exebuf[1024];
    GetModuleFileNameA(nullptr, exebuf, sizeof(exebuf));
    std::string base = exebuf;
    size_t s = base.find_last_of("/\\");
    base = s == std::string::npos ? "." : base.substr(0, s);
    for (const char* cand :
         {"tools/gsc-tool/gsc-tool.exe", "../tools/gsc-tool/gsc-tool.exe"}) {
        std::string p = (fs::path(base) / cand).string();
        DWORD a = GetFileAttributesA(p.c_str());
        if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY))
            return p;
    }
    // 2) previously extracted embedded copy
    char tmp[MAX_PATH];
    GetTempPathA(MAX_PATH, tmp);
    std::string dir = std::string(tmp) + "gscpack";
    std::string target = dir + "\\gsc-tool.exe";
    DWORD a = GetFileAttributesA(target.c_str());
    if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY))
        return target;
    // 3) extract the embedded RCDATA resource (release builds)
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
    fprintf(stderr, "info: extracted embedded gsc-tool.exe -> %s\n",
            target.c_str());
    return target;
}

static uint32_t crc32_of(const bytes& d) {
    return uint32_t(mz_crc32(0, d.data(), d.size()));
}
static uint32_t crc32_of_file(const std::string& p) {
    return crc32_of(read_file(p));
}
static uint32_t crc32_of_str(const std::string& s) {
    return uint32_t(mz_crc32(0, (const unsigned char*)s.data(), s.size()));
}

// ---------------- manifest -------------------------------------------------

struct Entry {                 // 'A' line
    bool named;
    std::string key;           // zone name (named) or slid hex (slot)
    std::string rel;           // tree path without extension
    uint32_t stock_crc;
};
struct SrcLine {               // 'S' line
    std::string rel;
    uint32_t gsc_crc;
};

struct Manifest {
    std::vector<std::string> ffs;
    std::vector<Entry> entries;
    std::map<std::string, uint32_t> src_crc;  // rel -> .gsc crc
    std::string path;

    void load(const std::string& tree) {
        path = (fs::path(tree) / "gscpack.manifest").string();
        std::ifstream in(path);
        if (!in) throw std::runtime_error("manifest not found: " + path +
                                          " (run 'gscpack dump' first)");
        std::string line;
        while (std::getline(in, line)) {
            if (line.empty() || line[0] == '#') continue;
            std::vector<std::string> f;
            size_t p = 0;
            for (;;) {
                size_t t = line.find('\t', p);
                f.push_back(line.substr(p, t == std::string::npos
                                                ? std::string::npos
                                                : t - p));
                if (t == std::string::npos) break;
                p = t + 1;
            }
            if (f[0] == "F") ffs.push_back(f[1]);
            else if (f[0] == "A")
                entries.push_back({f[1] == "named", f[2], f[3],
                                   uint32_t(std::stoul(f[4], nullptr, 16))});
            else if (f[0] == "S")
                src_crc[f[1]] = uint32_t(std::stoul(f[2], nullptr, 16));
        }
    }
    void save() {
        std::ofstream out(path);
        out << "# gscpack manifest v1\n";
        for (auto& f : ffs) out << "F\t" << f << "\n";
        for (auto& e : entries)
            out << "A\t" << (e.named ? "named" : "slot") << "\t" << e.key
                << "\t" << e.rel << "\t" << std::hex << e.stock_crc << "\n";
        for (auto& [rel, crc] : src_crc)
            out << "S\t" << rel << "\t" << std::hex << crc << "\n";
    }
};

// extract the meaningful error lines from gsc-tool output ([ERROR]:...),
// falling back to the last non-empty lines; capped for sane printing
static std::string error_excerpt(const std::string& msg, size_t max_lines = 6) {
    std::vector<std::string> errs, all;
    size_t p = 0;
    while (p <= msg.size()) {
        size_t e = msg.find('\n', p);
        std::string line = msg.substr(
            p, e == std::string::npos ? std::string::npos : e - p);
        while (!line.empty() && line.back() == '\r') line.pop_back();
        if (!line.empty()) {
            all.push_back(line);
            if (line.find("ERROR") != std::string::npos ||
                line.find("error") != std::string::npos)
                errs.push_back(line);
        }
        if (e == std::string::npos) break;
        p = e + 1;
    }
    std::vector<std::string>& src = errs.empty() ? all : errs;
    size_t begin = src.size() > max_lines ? src.size() - max_lines : 0;
    std::string out;
    for (size_t i = begin; i < src.size(); i++) {
        out += src[i];
        if (i + 1 < src.size()) out += "\n";
    }
    return out;
}

// ---------------- naming (port of the import-coverage + Jaccard heuristics))

static std::regex DEF_RX(R"(^\s{0,4}(?:autoexec\s+)?([A-Za-z_]\w*)\s*\()",
                         std::regex::optimize | std::regex::multiline);
static std::regex IMP_RX(R"(([A-Za-z_][\w/\\+]*?)::([A-Za-z_]\w*)\s*\()",
                         std::regex::optimize);

static std::set<std::string> defined_funcs(const std::string& text) {
    std::set<std::string> out;
    auto begin = std::sregex_iterator(text.begin(), text.end(), DEF_RX);
    for (auto it = begin; it != std::sregex_iterator(); ++it)
        out.insert((*it)[1].str());
    return out;
}

static std::string norm_key(std::string s) {
    for (auto& c : s) if (c == '\\') c = '/';
    return s;
}

// moves a slot's .gsc/.gscbin to its canonical path inside the tree
static bool rename_slot(const std::string& tree, const std::string& from_rel,
                        const std::string& to_rel) {
    bool moved = false;
    for (const char* ext : {".gsc", ".gscbin"}) {
        fs::path src = fs::path(tree) / (from_rel + ext);
        fs::path dst = fs::path(tree) / (to_rel + ext);
        if (fs::exists(src) && !fs::exists(dst)) {
            fs::create_directories(dst.parent_path());
            fs::rename(src, dst);
            moved = true;
        }
    }
    return moved;
}

static void naming_pass(const std::string& tree, const std::string& ref,
                        Manifest& man) {
    // gather defined funcs of every slot file + imports of every file
    std::map<std::string, std::set<std::string>> slotfuncs;  // rel -> funcs
    std::map<std::string, std::set<std::string>> imports;    // canon -> funcs
    for (auto& e : fs::recursive_directory_iterator(tree)) {
        if (!e.is_regular_file() || e.path().extension() != ".gsc") continue;
        std::string rel = norm_key(
            fs::relative(e.path(), tree).generic_string());
        rel = rel.substr(0, rel.size() - 4);  // strip .gsc
        std::ifstream f(e.path());
        std::stringstream ss;
        ss << f.rdbuf();
        std::string text = ss.str();
        bool is_slot = rel.rfind("_slots/", 0) == 0;
        if (is_slot) slotfuncs[rel] = defined_funcs(text);
        auto begin = std::sregex_iterator(text.begin(), text.end(), IMP_RX);
        for (auto it = begin; it != std::sregex_iterator(); ++it) {
            std::string canon = norm_key((*it)[1].str());
            if (!is_slot)  // slots may self-reference, skip their own leaf
                imports[canon].insert((*it)[2].str());
            else if (canon != rel.substr(7))
                imports[canon].insert((*it)[2].str());
        }
    }
    // pass 1: import coverage  (canon -> best slot)
    std::map<std::string, std::pair<std::string, double>> slot2canon;
    for (auto& [canon, fsset] : imports) {
        if (fsset.size() < 2) continue;
        std::string best;
        double bs = 0;
        for (auto& [rel, defs] : slotfuncs) {
            size_t hit = 0;
            for (auto& fn : fsset) if (defs.count(fn)) hit++;
            double cov = double(hit) / double(fsset.size());
            if (cov > bs) { bs = cov; best = rel; }
        }
        if (!best.empty() && bs >= 0.5) {
            auto& cur = slot2canon[best];
            if (cur.second < bs) cur = {canon, bs};
        }
    }
    // pass 2: Jaccard vs reference tree
    if (!ref.empty() && fs::exists(ref)) {
        std::map<std::string, std::pair<std::string, std::set<std::string>>>
            refidx;  // leaf -> (full rel, funcs)
        for (auto& e : fs::recursive_directory_iterator(ref)) {
            if (!e.is_regular_file() || e.path().extension() != ".gsc")
                continue;
            std::string rel = norm_key(
                fs::relative(e.path(), ref).generic_string());
            std::string leaf = fs::path(rel).stem().string();
            std::ifstream f(e.path());
            std::stringstream ss;
            ss << f.rdbuf();
            std::string text = ss.str();
            auto& slot = refidx[leaf];
            if (slot.first.empty()) slot.first = rel.substr(0, rel.size() - 4);
            auto defs = defined_funcs(text);
            slot.second.insert(defs.begin(), defs.end());
        }
        for (auto& [rel, defs] : slotfuncs) {
            if (slot2canon.count(rel)) continue;  // import coverage won
            std::string leaf = fs::path(rel).filename().string();
            auto it = refidx.find(leaf);
            if (it == refidx.end()) continue;
            auto& rf = it->second.second;
            if (rf.size() < 5 || defs.size() < 5) continue;
            size_t inter = 0;
            for (auto& fn : defs) if (rf.count(fn)) inter++;
            size_t uni = defs.size() + rf.size() - inter;
            double j = uni ? double(inter) / double(uni) : 0;
            if (j >= 0.5 && !slot2canon.count(rel))
                slot2canon[rel] = {it->second.first, j};
        }
    }
    // apply renames
    int renamed = 0;
    std::ofstream names((fs::path(tree) / "_NAMES.txt").string());
    names << "# slot -> canonical name (imports/jaccard coverage)\n";
    for (auto& [slot_rel, cc] : slot2canon) {
        bool ok = rename_slot(tree, slot_rel, cc.first);
        names << slot_rel << " -> " << cc.first << " "
              << (cc.second >= 1 ? "imports" : "jaccard") << " "
              << cc.second << (ok ? "" : " (target busy)")
              << "\n";
        if (!ok) continue;
        renamed++;
        for (auto& e : man.entries)
            if (e.rel == slot_rel) e.rel = cc.first;
        auto s = man.src_crc.find(slot_rel);
        if (s != man.src_crc.end()) {
            man.src_crc[cc.first] = s->second;
            man.src_crc.erase(s);
        }
    }
    printf("naming   : %zu slots, renamed %d\n", slotfuncs.size(), renamed);
}

// ---------------- dump -----------------------------------------------------

int cmd_dump(const std::vector<std::string>& ffs, const std::string& outdir,
             int jobs, const std::string& ref, const std::string& gsc_tool_in) {
    std::string gt = gsc_tool_in.empty() ? find_gsc_tool() : gsc_tool_in;
    if (gt.empty() || !fs::exists(gt)) {
        fprintf(stderr,
                "ERROR: gsc-tool.exe not found (embedded resource missing or "
                "pass --gsc-tool <path>)\n");
        return 1;
    }
    fs::create_directories(outdir);
    std::string tree = outdir;
    if (fs::exists(fs::path(tree) / "gscpack.manifest"))
        throw std::runtime_error("tree already dumped: " + tree +
                                 " (use a fresh directory)");
    Manifest man;

    // extract
    for (auto& ffpath : ffs) {
        bytes raw = read_file(ffpath);
        bytes zone;
        if (is_u100(raw)) {
            mz_stream s{};
            mz_inflateInit(&s);
            s.next_in = raw.data() + S100_OFF;
            s.avail_in = mz_uint32(raw.size() - S100_OFF);
            uint8_t tmpb[65536];
            for (;;) {
                s.next_out = tmpb;
                s.avail_out = sizeof(tmpb);
                int st = mz_inflate(&s, MZ_NO_FLUSH);
                zone.insert(zone.end(), tmpb, tmpb + (sizeof(tmpb) - s.avail_out));
                if (st == MZ_STREAM_END) break;
                if (st != MZ_OK && st != MZ_BUF_ERROR) break;
                if (s.avail_in == 0) break;
            }
            mz_inflateEnd(&s);
        } else {
            FF f = parse(raw);
            zone = stream_split(f).zone;
        }
        auto assets = scan_scripts(zone);
        printf("%s : %zu script assets\n", ffpath.c_str(), assets.size());
        std::string ffbase = fs::path(ffpath).stem().string();
        for (auto& a : assets) {
            std::string rel = relpath_for_name(a.name);
            if (fs::exists(fs::path(tree) / (rel + ".gscbin")))
                rel = "_dup_" + ffbase + "/" + rel;  // same name in two FFs
            GscBin g;
            g.name = a.name;
            g.csize = a.csize;
            g.usize = a.usize;
            g.codelen = a.codelen;
            mz_ulong bound = mz_compressBound(mz_ulong(a.stack.size())) + 64;
            g.comp_stack.resize(size_t(bound));
            mz_ulong cs = bound;
            mz_compress2(g.comp_stack.data(), &cs, a.stack.data(),
                         mz_ulong(a.stack.size()), 9);
            g.comp_stack.resize(size_t(cs));
            g.csize = uint32_t(g.comp_stack.size());
            g.code = a.code;
            bytes blob = write_gscbin(g);
            fs::path p = fs::path(tree) / (rel + ".gscbin");
            fs::create_directories(p.parent_path());
            write_file(p.string(), blob);
            char keyhex[16];
            snprintf(keyhex, sizeof(keyhex), "%08X", a.slid);
            man.entries.push_back({a.named, a.named ? a.name : keyhex,
                                   rel, crc32_of(blob)});
            man.src_crc[rel] = 0;  // no .gsc yet
        }
        man.ffs.push_back(ffpath);
    }

    // decompile pass (threaded): gsc-tool -m decomp next to each .gscbin
    std::atomic<size_t> next{0};
    std::atomic<int> deok{0}, defail{0};
    std::mutex fmux;
    std::mutex crcmux;
    std::vector<std::string> defails;
    size_t total = man.entries.size();
    auto worker = [&]() {
        for (;;) {
            size_t i = next++;
            if (i >= total) return;
            Entry& e = man.entries[i];
            fs::path gsb = fs::absolute(fs::path(tree) / (e.rel + ".gscbin"));
            fs::path wd = gsb.parent_path();
            std::string msg;
            std::string args = "-m decomp -g iw5 -s pc -i server \"" +
                               gsb.string() + "\"";
            bool ok = run_gsc_tool(gt, wd.string(), args, msg, 120000);
            fs::path prod = wd / "decompiled" / "iw5" /
                            (gsb.stem().string() + ".gsc");
            if (ok && fs::exists(prod)) {
                fs::path dst = wd / (gsb.stem().string() + ".gsc");
                fs::rename(prod, dst);
                uint32_t crc = crc32_of_file(dst.string());
                {
                    std::lock_guard<std::mutex> lk(crcmux);
                    man.src_crc[e.rel] = crc;
                }
                deok++;
            } else {
                defail++;
                std::lock_guard<std::mutex> lk(fmux);
                size_t p = msg.find_last_of("\n");
                std::string exc = error_excerpt(msg);
                defails.push_back(e.rel + "  [" + exc + "]");
            }
        }
    };
    {
        std::vector<std::thread> pool;
        for (int t = 0; t < jobs; t++) pool.emplace_back(worker);
        for (auto& t : pool) t.join();
    }
    printf("decomp   : %d ok, %d failed\n", int(deok), int(defail));

    // name the slots
    naming_pass(tree, ref, man);

    man.path = (fs::path(tree) / "gscpack.manifest").string();
    man.save();
    printf("tree     : %s (%zu assets)\n", tree.c_str(), total);
    if (!defails.empty()) {
        printf("decomp failures:\n");
        size_t show = std::min<size_t>(defails.size(), 15);
        for (size_t i = 0; i < show; i++)
            printf("  %-60s\n", defails[i].c_str());
        if (defails.size() > show)
            printf("  ... +%zu more\n", defails.size() - show);
    }
    return 0;
}

// ---------------- build ----------------------------------------------------

int cmd_build(const std::string& tree, const std::string& ff_filter, int jobs,
              int level, bool no_install, const std::string& gsc_tool_in) {
    std::string gt = gsc_tool_in.empty() ? find_gsc_tool() : gsc_tool_in;
    if (gt.empty() || !fs::exists(gt)) {
        fprintf(stderr,
                "ERROR: gsc-tool.exe not found (embedded resource missing or "
                "pass --gsc-tool <path>)\n");
        return 1;
    }

    Manifest man;
    man.load(tree);

    std::set<std::string> wanted;
    if (!ff_filter.empty()) wanted.insert(ff_filter);

    int total_compiled = 0, total_kept = 0, total_fail = 0;
    for (auto& ffpath : man.ffs) {
        if (!wanted.empty() && !wanted.count(ffpath)) continue;
        bytes raw = read_file(ffpath);
        bool u100 = is_u100(raw);
        bytes zone;
        FF f;
        if (u100) {
            mz_stream s{};
            mz_inflateInit(&s);
            s.next_in = raw.data() + S100_OFF;
            s.avail_in = mz_uint32(raw.size() - S100_OFF);
            uint8_t tmpb[65536];
            for (;;) {
                s.next_out = tmpb;
                s.avail_out = sizeof(tmpb);
                int st = mz_inflate(&s, MZ_NO_FLUSH);
                zone.insert(zone.end(), tmpb,
                            tmpb + (sizeof(tmpb) - s.avail_out));
                if (st == MZ_STREAM_END) break;
                if (st != MZ_OK && st != MZ_BUF_ERROR) break;
                if (s.avail_in == 0) break;
            }
            mz_inflateEnd(&s);
        } else {
            f = parse(raw);
            zone = stream_split(f).zone;
        }
        auto assets = scan_scripts(zone);
        // index
        std::map<std::string, const ScriptAsset*> byname;
        std::map<uint32_t, const ScriptAsset*> byslid;
        for (auto& a : assets) {
            if (a.named) byname[a.name] = &a;
            else byslid[a.slid] = &a;
        }
        // phase 1: split into changed/unchanged (manifest S-line crc)
        struct Job {
            const Entry* e;
            const ScriptAsset* a;
        };
        size_t n_unchanged = 0;
        std::vector<Job> jobs_changed;
        std::vector<std::pair<const Entry*, std::string>> missing;
        for (auto& e : man.entries) {
            const ScriptAsset* a = nullptr;
            if (e.named) {
                auto it = byname.find(e.key);
                if (it != byname.end()) a = it->second;
            } else {
                uint32_t slid = uint32_t(std::stoul(e.key, nullptr, 16));
                auto it = byslid.find(slid);
                if (it != byslid.end()) a = it->second;
            }
            if (!a) continue;  // asset belongs to another ff
            fs::path gsc = fs::path(tree) / (e.rel + ".gsc");
            if (!fs::exists(gsc)) {
                missing.push_back({&e, "no .gsc (decomp failed at dump)"});
                continue;
            }
            uint32_t crc = crc32_of_file(gsc.string());
            auto sc = man.src_crc.find(e.rel);
            if (sc != man.src_crc.end() && sc->second == crc && crc != 0) {
                n_unchanged++;
                continue;
            }
            jobs_changed.push_back({&e, a});
        }

        // compile jobs in parallel
        std::mutex rmux;
        std::atomic<size_t> nj{0};
        std::atomic<int> nok{0}, nfail{0};
        std::vector<std::pair<const Entry*, std::string>> fails;
        struct Compiled {
            const Entry* e;
            GscBin g;
        };
        std::vector<Compiled> compiled;
        auto cw = [&]() {
            char tmproot[MAX_PATH];
            GetTempPathA(MAX_PATH, tmproot);
            for (;;) {
                size_t i = nj++;
                if (i >= jobs_changed.size()) return;
                Job& j = jobs_changed[i];
                std::string wdir = std::string(tmproot) + "gscpack_b_" +
                                   std::to_string(GetCurrentProcessId()) + "_" +
                                   std::to_string(i);
                std::error_code ec;
                fs::create_directories(wdir, ec);
                // keep the real script name so compiler errors reference it
                std::string srcname =
                    fs::path(j.e->rel).filename().string() + ".gsc";
                fs::path gsc = fs::path(tree) / (j.e->rel + ".gsc");
                fs::copy_file(gsc, fs::path(wdir) / srcname,
                              fs::copy_options::overwrite_existing);
                std::string msg;
                bool ok = run_gsc_tool(
                    gt, wdir,
                    "-m comp -g iw5 -s pc -i server " + srcname, msg, 120000);
                // gsc-tool names the output after the input file stem
                fs::path outp = fs::path(wdir) / "compiled" / "iw5" /
                    (fs::path(srcname).stem().string() + ".gscbin");
                Compiled c{j.e, GscBin{}};
                if (ok && fs::exists(outp)) {
                    c.g = parse_gscbin(read_file(outp.string()));
                    {
                        std::lock_guard<std::mutex> lk(rmux);
                        compiled.push_back(c);
                    }
                    nok++;
                } else {
                    nfail++;
                    std::string exc = error_excerpt(msg);
                    std::lock_guard<std::mutex> lk(rmux);
                    fails.push_back({j.e, exc});
                }
                fs::remove_all(wdir, ec);
            }
        };
        {
            std::vector<std::thread> pool;
            for (int t = 0; t < jobs; t++) pool.emplace_back(cw);
            for (auto& t : pool) t.join();
        }
        // loud, immediate compile-error report (before injection continues)
        if (!fails.empty()) {
            printf("  ---- compile errors (%zu) ----"
                   "----------------------------------------\n",
                   fails.size());
            for (auto& [e, m] : fails) {
                printf("  %s.gsc\n", e->rel.c_str());
                size_t p = 0;
                while (p <= m.size()) {
                    size_t q = m.find('\n', p);
                    std::string line = m.substr(
                        p, q == std::string::npos ? std::string::npos : q - p);
                    if (!line.empty()) printf("      %s\n", line.c_str());
                    if (q == std::string::npos) break;
                    p = q + 1;
                }
            }
            printf("  stock bytes kept for failed scripts; FF rebuilt anyway\n");
        }

        // phase 2: inject (serial, zone mutates)
        for (auto& c : compiled) {
            const ScriptAsset* a = nullptr;
            if (c.e->named) {
                auto it = byname.find(c.e->key);
                if (it != byname.end()) a = it->second;
            } else {
                uint32_t slid = uint32_t(std::stoul(c.e->key, nullptr, 16));
                auto it = byslid.find(slid);
                if (it != byslid.end()) a = it->second;
            }
            if (!a) continue;
            long delta = patch_asset(zone, *a, c.g.csize, c.g.usize,
                                     c.g.codelen, c.g.comp_stack.data(),
                                     c.g.code.data(), true);
            (void)delta;
            man.src_crc[c.e->rel] = crc32_of_file(
                (fs::path(tree) / (c.e->rel + ".gsc")).string());
        }

        // phase 2b: brand-new tree files (.gsc not in the manifest) become
        // fresh zone assets (maps/mp/mods/... mini-mods). Idempotent: if the
        // asset name is already in the zone it is patched instead.
        {
            std::set<std::string> known;
            for (auto& e : man.entries) known.insert(e.rel);
            std::vector<fs::path> news;
            for (auto& ent : fs::recursive_directory_iterator(tree)) {
                if (!ent.is_regular_file()) continue;
                if (ent.path().extension() != ".gsc") continue;
                fs::path relp = fs::relative(ent.path(), tree);
                relp.replace_extension();
                std::string rel = relp.generic_string();
                if (rel.rfind("_slots/", 0) == 0) continue;
                if (known.count(rel)) continue;
                news.push_back(ent.path());
            }
            if (!news.empty()) {
                int nadd = 0;
                char tmproot[MAX_PATH];
                GetTempPathA(MAX_PATH, tmproot);
                for (auto& p : news) {
                    fs::path relp = fs::relative(p, tree);
                    relp.replace_extension();
                    std::string rel = relp.generic_string();
                    std::string wdir = std::string(tmproot) + "gscpack_n_" +
                                       std::to_string(GetCurrentProcessId()) +
                                       "_" + std::to_string(nadd);
                    std::error_code ec;
                    fs::create_directories(wdir, ec);
                    std::string srcname = fs::path(p).filename().string();
                    fs::copy_file(p, fs::path(wdir) / srcname,
                                  fs::copy_options::overwrite_existing);
                    std::string msg;
                    bool ok = run_gsc_tool(gt, wdir,
                                           "-m comp -g iw5 -s pc -i server " +
                                               srcname,
                                           msg, 120000);
                    fs::path outp = fs::path(wdir) / "compiled" / "iw5" /
                                    (fs::path(srcname).stem().string() +
                                     ".gscbin");
                    if (!ok || !fs::exists(outp)) {
                        fprintf(stderr, "  FAIL(new) %s : %s\n", rel.c_str(),
                                msg.c_str());
                        fs::remove_all(wdir, ec);
                        continue;
                    }
                    GscBin g = parse_gscbin(read_file(outp.string()));
                    g.name = rel;
                    auto it = byname.find(rel);
                    if (it != byname.end()) {
                        patch_asset(zone, *it->second, g.csize, g.usize,
                                    g.codelen, g.comp_stack.data(),
                                    g.code.data(), true);
                        printf("  mod %s (patched existing)\n", rel.c_str());
                    } else {
                        append_asset(zone, rel, g);
                        printf("  mod %s (new asset added)\n", rel.c_str());
                    }
                    man.src_crc[rel] = crc32_of_file(p.string());
                    nadd++;
                    fs::remove_all(wdir, ec);
                }
                if (nadd) printf("  new-mod assets: %d\n", nadd);
            }
        }

        // rebuild + install
        bytes tpl = load_pad_template(
            [] { char buf[1024]; GetModuleFileNameA(nullptr, buf, sizeof(buf));
                 std::string p(buf); size_t s = p.find_last_of("/\\");
                 return s == std::string::npos ? std::string(".")
                                               : p.substr(0, s); }(),
            nullptr);
        bytes out;
        if (u100) out = rebuild_u100(raw, zone, level);
        else out = rebuild(f, zone, level, tpl, nullptr);
        std::string target = ffpath;
        if (!no_install) {
            std::string stock = target + ".stock";
            if (!fs::exists(stock)) {
                fs::copy_file(target, stock,
                              fs::copy_options::overwrite_existing);
            }
        } else {
            target = ffpath + ".mod";
        }
        write_file(target, out);
        total_compiled += int(nok);
        total_kept += int(jobs_changed.size() - nok);
        total_fail += int(nfail);
        printf("%-28s : %d compiled, %zu unchanged, %d failed, "
               "%zu missing-src, %zu assets -> %s (%.1f MB)\n",
               fs::path(ffpath).filename().string().c_str(), int(nok),
               n_unchanged, int(nfail), missing.size(), assets.size(),
               target.c_str(), double(out.size()) / 1048576.0);
        for (auto& [e, m] : fails)
            printf("  FAIL %s : %s\n", e->rel.c_str(), m.c_str());
        for (auto& [e, m] : missing)
            printf("  MISS %s : %s\n", e->rel.c_str(), m.c_str());
        // NOTE: entries belonging to other FFs were skipped - unchanged
    }
    man.save();
    printf("TOTAL    : %d compiled, %d kept stock, %d failed\n",
           total_compiled, total_kept, total_fail);
    return total_fail > 0 ? 1 : 0;
}

} // namespace ff
