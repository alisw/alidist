package: arrow
version: "v26.0.1-alice"
tag: apache-arrow-26.0.1-alice1
source: https://github.com/davidrohr/arrow.git
requires:
  - boost
  - lz4
  - Clang
  - protobuf
  - utf8proc
  - uriparser
  - OpenSSL:(?!osx)
  - xsimd
license: Apache-2.0
build_requires:
  - zlib
  - flatbuffers
  - RapidJSON
  - CMake
  - double-conversion
  - re2
  - alibuild-recipe-tools
  - ninja
  - Python
env:
  ARROW_HOME: "$ARROW_ROOT"
---
#!/bin/bash -e
mkdir -p "$INSTALLROOT"
case $ARCHITECTURE in
  osx*)
    # If we preferred system tools, we need to make sure we can pick them up.
    [[ -z $FLATBUFFERS_ROOT ]] && FLATBUFFERS_ROOT=$(dirname "$(dirname "$(which flatc)")")
    [[ -z $BOOST_ROOT ]] && BOOST_ROOT=$(brew --prefix boost)
    [[ -z $LZ4_ROOT ]] && LZ4_ROOT=$(dirname "$(dirname "$(which lz4)")")
    [[ -z $PROTOBUF_ROOT ]] && PROTOBUF_ROOT=$(dirname "$(dirname "$(which protoc)")")
    [[ -z $UTF8PROC_ROOT ]] && UTF8PROC_ROOT=$(brew --prefix utf8proc)
    [[ ! -d $FLATBUFFERS_ROOT ]] && unset FLATBUFFERS_ROOT
    [[ ! -d $BOOST_ROOT ]] && unset BOOST_ROOT
    [[ ! -d $LZ4_ROOT ]] && unset LZ4_ROOT
    [[ ! -d $PROTOBUF_ROOT ]] && unset PROTOBUF_ROOT
    SONAME=dylib
    cat >no-llvm-symbols.txt << EOF
_LLVM*
__ZN4llvm*
__ZNK4llvm*
__ZTIN4llvm*
__ZTSN4llvm*
__ZTVN4llvm*
__ZTVSt*N4llvm*
__ZTTN4llvm*
__ZGVN4llvm*
EOF
    CMAKE_SHARED_LINKER_FLAGS="-Wl,-unexported_symbols_list,$PWD/no-llvm-symbols.txt"
    CMAKE_OSX_SYSROOT=$(xcrun --show-sdk-path)
  ;;
  *)
    SONAME=so
    # Symbols coming from the static libraries we link (LLVM in particular) must
    # not end up in the dynamic symbol table, or they interpose the LLVM shipped
    # with the GPU drivers.
    CMAKE_SHARED_LINKER_FLAGS="-Wl,--exclude-libs,ALL"
  ;;
esac

# Downloaded by CMake, built, and linked statically (not needed at runtime):
#   zlib, lz4, brotli
#
# Taken from our stack, linked statically (not needed at runtime):
#   flatbuffers
#
# Taken from our stack, linked dynamically (needed at runtime):
#   boost

mkdir -p ./src_tmp
rsync -a --chmod=ug=rwX --exclude='**/.git' --delete --delete-excluded "$SOURCEDIR/" ./src_tmp/
case $ARCHITECTURE in
  osx*)
   # use compatible llvm@23 from brew, if available. This
   # must match the prefer_system_check in clang.sh
   CLANG_EXECUTABLE="${CLANG_REVISION:+$CLANG_ROOT/bin-safe/clang}"
   if [[ -z "${CLANG_EXECUTABLE}" ]] && brew --prefix --installed llvm@23 > /dev/null 2>&1; then
     CLANG_EXECUTABLE="$(brew --prefix llvm@23)/bin/clang"
   fi
   ;;
  *)
   CLANG_EXECUTABLE="${CLANG_ROOT}/bin-safe/clang"
   # Patch the version script to hide llvm symbols in the gandiva library, so
   # they cannot interpose the LLVM shipped with the GPU drivers. The patterns
   # inside the extern "C++" block match the *demangled* name, which covers the
   # llvm:: functions but not typeinfo / vtable / VTT / guard variables. The
   # latter are added as *mangled* patterns at top level (single leading
   # underscore on ELF): _ZTI (typeinfo), _ZTS (typeinfo name), _ZTV (vtable),
   # _ZTT (VTT), _ZGV (guard variable). _ZTVSt*N4llvm* also hides vtables for
   # std:: types instantiated on an llvm type (mangled _ZTVSt..., which the
   # _ZTVN4llvm* pattern does not match).
   sed -i.deleteme \
       -e '/^[[:space:]]*local:/ a \ \ \ \ \ \ _ZN4llvm*; _ZNK4llvm*; _ZTIN4llvm*; _ZTSN4llvm*; _ZTVN4llvm*; _ZTVSt*N4llvm*; _ZTTN4llvm*; _ZGVN4llvm*;' \
       -e '/^[[:space:]]*extern/ a \ \ \ \ \ \ llvm*; LLVM*;' \
       "./src_tmp/cpp/src/gandiva/symbols.map"
   ;;
esac

cmake ./src_tmp/cpp                                                                                 \
      ${CMAKE_SHARED_LINKER_FLAGS:+-DCMAKE_SHARED_LINKER_FLAGS="$CMAKE_SHARED_LINKER_FLAGS"}        \
      -DARROW_DEPENDENCY_SOURCE=SYSTEM                                                              \
      -G Ninja                                                                                      \
      -DCMAKE_BUILD_TYPE=Release                                                                    \
      ${CXXSTD:+-DCMAKE_CXX_STANDARD=$CXXSTD}                                                       \
      -DBUILD_SHARED_LIBS=TRUE                                                                      \
      -DARROW_BUILD_BENCHMARKS=OFF                                                                  \
      -DARROW_BUILD_TESTS=OFF                                                                       \
      -DARROW_ENABLE_TIMING_TESTS=OFF                                                               \
      -DARROW_USE_GLOG=OFF                                                                          \
      -DARROW_JEMALLOC=OFF                                                                          \
      -DARROW_HDFS=OFF                                                                              \
      -DARROW_IPC=ON                                                                                \
      ${THRIFT_ROOT:+-DARROW_PARQUET=ON}                                                            \
      ${THRIFT_ROOT:+-DThrift_ROOT="$THRIFT_ROOT"}                                                  \
      ${FLATBUFFERS_ROOT:+-DFlatbuffers_ROOT="$FLATBUFFERS_ROOT"}                                   \
      -DCMAKE_INSTALL_LIBDIR="lib"                                                                  \
      -DARROW_WITH_LZ4=ON                                                                           \
      ${RAPIDJSON_ROOT:+-DRapidJSON_ROOT="$RAPIDJSON_ROOT"}                                         \
      ${URIPARSER_ROOT:+-Duriparser_ROOT="$URIPARSER_ROOT"}                                         \
      ${RE2_ROOT:+-DRE2_ROOT="$RE2_ROOT"}                                                           \
      ${PROTOBUF_ROOT:+-DProtobuf_LIBRARY="$PROTOBUF_ROOT/lib/libprotobuf.$SONAME"}                 \
      ${PROTOBUF_ROOT:+-DProtobuf_LITE_LIBRARY="$PROTOBUF_ROOT/lib/libprotobuf-lite.$SONAME"}       \
      ${PROTOBUF_ROOT:+-DProtobuf_PROTOC_LIBRARY="$PROTOBUF_ROOT/lib/libprotoc.$SONAME"}            \
      ${PROTOBUF_ROOT:+-DProtobuf_INCLUDE_DIR="$PROTOBUF_ROOT/include"}                             \
      ${PROTOBUF_ROOT:+-DProtobuf_PROTOC_EXECUTABLE="$PROTOBUF_ROOT/bin/protoc"}                    \
      ${BOOST_ROOT:+-DBoost_ROOT="$BOOST_ROOT"}                                                     \
      ${LZ4_ROOT:+-DLZ4_ROOT="$LZ4_ROOT"}                                                           \
      ${UTF8PROC_ROOT:+-Dutf8proc_ROOT="$UTF8PROC_ROOT"}                                            \
      ${OPENSSL_ROOT:+-DOpenSSL_ROOT="$OPENSSL_ROOT"}                                               \
      ${CLANG_ROOT:+-DLLVM_DIR="$CLANG_ROOT"}                                                       \
      ${PYTHON_ROOT:+-DPython3_EXECUTABLE="$(which python3)"}                                       \
      ${XSIMD_REVISION:+-Dxsimd_DIR=${XSIMD_ROOT}}                                                  \
      -DARROW_WITH_SNAPPY=OFF                                                                       \
      -DARROW_WITH_ZSTD=OFF                                                                         \
      -DARROW_WITH_BROTLI=OFF                                                                       \
      -DARROW_WITH_ZLIB=ON                                                                          \
      -DARROW_NO_DEPRECATED_API=ON                                                                  \
      -DCMAKE_INSTALL_PREFIX="$INSTALLROOT"                                                         \
      -DARROW_TENSORFLOW=ON                                                                         \
      -DARROW_GANDIVA=ON                                                                            \
      -DARROW_LLVM_USE_SHARED=OFF                                                                   \
      -DARROW_COMPUTE=ON                                                                            \
      -DARROW_DATASET=ON                                                                            \
      -DARROW_FILESYSTEM=ON                                                                         \
      -DARROW_BUILD_STATIC=OFF                                                                      \
      -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=ON                                                        \
      ${GCC_TOOLCHAIN_REVISION:+-DGCC_TOOLCHAIN_ROOT="$(find "$GCC_TOOLCHAIN_ROOT/lib" -name crtbegin.o -exec dirname {} \;)"} \
      -DCLANG_EXECUTABLE="$CLANG_EXECUTABLE"                                                        \
      ${CMAKE_OSX_SYSROOT:+-DCMAKE_OSX_SYSROOT=${CMAKE_OSX_SYSROOT}}

cmake --build . -- ${JOBS:+-j $JOBS} install
find "$INSTALLROOT/share" -name '*-gdb.py' -exec mv {} "$INSTALLROOT/lib" \;

# Modulefile
mkdir -p "$INSTALLROOT/etc/modulefiles"
alibuild-generate-module --lib --cmake > "$INSTALLROOT/etc/modulefiles/$PKGNAME"
