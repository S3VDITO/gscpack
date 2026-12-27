// pipeline.hpp - full modding pipeline over a source tree:
//   dump : ff(s) -> extract all script assets -> decompile (gsc-tool)
//          -> name numeric slots (import coverage + Jaccard vs reference)
//          -> source tree + gscpack.manifest
//   build: source tree -> compile changed .gsc only -> inject into zones
//          -> rebuild FFs (signed + u100) -> auto-install (.stock backup)
#pragma once
#include <string>
#include <vector>

namespace ff {

// Shared gsc-tool runner (comp/decomp), cwd=workdir, captures output.
bool run_gsc_tool(const std::string& exe, const std::string& workdir,
                  const std::string& args, std::string& out_msg,
                  unsigned timeout_ms);

// Locate gsc-tool.exe: vendored layout next to the exe, then the copy
// extracted from the embedded resource (%TEMP%\gscpack\gsc-tool.exe),
// extracting it on first use. Returns empty string if nothing found.
std::string find_gsc_tool();

// gscpack dump <ff...> -o DIR [--jobs N] [--ref DIR] [--gsc-tool EXE]
int cmd_dump(const std::vector<std::string>& ffs, const std::string& outdir,
             int jobs, const std::string& ref, const std::string& gsc_tool);

// gscpack build DIR [--ff PATH] [--jobs N] [--level 6] [--no-install]
//                   [--gsc-tool EXE]
int cmd_build(const std::string& tree, const std::string& ff_filter, int jobs,
              int level, bool no_install, const std::string& gsc_tool);

} // namespace ff
