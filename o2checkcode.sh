package: o2checkcode
version: "1.0"
requires:
  - O2
  - o2codechecker
license: GPL-3.0
build_requires:
  - CMake
  - alibuild-recipe-tools
force_rebuild: true
---
#!/bin/bash -e

# Runs a set of (selected) code checks on the O2 code-base. Assumes the
# compile_commands.json file is available under $O2_ROOT
cp "${O2_ROOT}"/compile_commands.json .

# We will try to setup a list of files to be checked by using 2 specific Git commits to compare

# Heuristically guess source directory

O2_SRC=$(python3 -c 'import json, os; print(os.path.commonpath([x["file"] for x in json.loads(open("compile_commands.json").read()) if "sw/BUILD" not in x["file"] and "G__" not in x["file"] and x["file"].endswith(".cxx")]))')
[[ -e "$O2_SRC"/CMakeLists.txt ]]

# We have something to compare our working directory to (ALIBUILD_BASE_HASH). We check only the
# changed files (including the untracked ones) if the list of relevant files that changed is up to
# 50 entries long
if [[ -n "${ALIBUILD_BASE_HASH:-}" ]]; then
  pushd "$O2_SRC" || exit 1
    [[ -d .git ]]
    ( git diff --name-only $ALIBUILD_BASE_HASH${ALIBUILD_HEAD_HASH:+...$ALIBUILD_HEAD_HASH} || { echo "Git diff failed."; exit 0; } ; git ls-files --others --exclude-standard ) | ( grep -E '\.cxx$|\.h$' || true ) | sort -u > $BUILDDIR/changed
    if [[ $(cat $BUILDDIR/changed | wc -l) -le 50 ]]; then
      O2_CHECKCODE_CHANGEDFILES=$(while read FILE; do [[ -e "$O2_SRC/$FILE" ]] && echo "$FILE" || true; done < <(cat $BUILDDIR/changed) | \
                                  xargs echo | sed -e 's/ /:/g')
      if [[ ! $O2_CHECKCODE_CHANGEDFILES ]]; then
        echo "Nothing changed with respect to base commit: not checking anything"
        exit 0
      fi
    fi
  popd || exit 1
fi

# Call a tool to filter out unwanted sources (ROOT dicts, etc) from the compilations database.
# Further, also optionally restrict the checks on a specific set of files, which can be passed here via means of the
# environment variable O2_CHECKCODE_CHANGEDFILES. The environment variable is supposed to hold a colon separated list of files.
ThinCompilationsDatabase.py -exclude-files '(?:.*G\_\_.*\.cxx|.*\.pb.cc|.*\_amalgamated\..*|.*\.cu$|.*\.hip$)' ${O2_CHECKCODE_CHANGEDFILES:+-use-files ${O2_CHECKCODE_CHANGEDFILES}}
# Drop vendored 3rdparty sources and generated sources in the build directory (no .clang-tidy there, so no checks
# enabled); ThinCompilationsDatabase.py matches -exclude-files on the basename only.
python3 -c 'import json; db = [e for e in json.load(open("thinned_compile_commands.json")) if "/3rdparty/" not in e["file"] and "sw/BUILD" not in e["file"]]; json.dump(db, open("compile_commands.json", "w"), indent=1)'

pushd "$O2_SRC" || exit 1 # Needed to auto-detect .clang-tidy in the source directory.
[[ -e .clang-tidy ]] && echo "Found configuration file: $O2_SRC/.clang-tidy"
echo "Additional checks on command line: \"${O2_CHECKER_CHECKS=""}\""
$CLANG_ROOT/bin-safe/clang-tidy --load $O2CODECHECKER_ROOT/lib/libclangTidyAliceO2Module.so --list-checks -checks="$O2_CHECKER_CHECKS"
# GCC installation of the toolchain O2 was compiled with
GCC_INSTALL_DIR=
if [[ $GCC_TOOLCHAIN_REVISION ]]; then
  GCC_INSTALL_DIR=$(find "$GCC_TOOLCHAIN_ROOT/lib" -name crtbegin.o -exec dirname {} \; | head -n1)
fi
# Run C++ checks. -Wno-error overrides the -Werror of PR builds, which would otherwise
# turn compiler warnings into errors that clang-tidy cannot filter out with -checks.
run_O2CodeChecker.py ${JOBS+-j $JOBS} \
  -clang-tidy-binary $CLANG_ROOT/bin-safe/clang-tidy \
  -clang-apply-replacements-binary "$CLANG_ROOT/bin-safe/clang-apply-replacements" \
  -extra-args="--load $O2CODECHECKER_ROOT/lib/libclangTidyAliceO2Module.so --extra-arg=-Wno-error${GCC_INSTALL_DIR:+ --extra-arg=--gcc-install-dir=$GCC_INSTALL_DIR}" \
  -header-filter='.*SOURCES(?!.*/3rdparty/).*' \
  -p="${BUILDDIR}" \
  ${O2_CHECKER_FIX:+-fix} -checks="$O2_CHECKER_CHECKS" 2>&1 | tee "${BUILDDIR}/error-log.txt"
popd || exit 1

# Show only errors from the log, break in case some were found.
# -a: The log can contain NULL bytes, which would make grep treat it as binary and print nothing.
grep -a -v clang-diagnostic-error error-log.txt | grep -a -E ".+: error: " | sort -V | uniq > errors.txt || true
grep -a -v clang-diagnostic-error error-log.txt | grep -a -E ".+: warning: " | sort -V | uniq > warnings.txt || true
N_ERROR=$(wc -l < errors.txt)
N_WARNING=$(wc -l < warnings.txt)
echo -e "\n\n========== List of errors found =========="
echo "Found $N_ERROR errors and $N_WARNING warnings."
[[ $N_ERROR -gt 0 ]] && cat errors.txt
[[ $N_WARNING -gt 0 ]] && cat warnings.txt
[[ $N_ERROR -gt 0 ]] && exit 1

# Dummy modulefile
mkdir -p $INSTALLROOT/etc/modulefiles
alibuild-generate-module > $INSTALLROOT/etc/modulefiles/$PKGNAME
