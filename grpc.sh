package: grpc
version: "%(tag_basename)s"
tag: v1.74.0
requires:
  - protobuf
  - c-ares
  - "OpenSSL:(?!osx)"
  - "GCC-Toolchain:(?!osx)"
  - re2
license: Apache-2.0
build_requires:
  - CMake
  - abseil
  - ninja
source: https://github.com/grpc/grpc
incremental_recipe: |
  cmake --build . -- ${JOBS:+-j$JOBS} install
  mkdir -p $INSTALLROOT/etc/modulefiles && rsync -a --delete etc/modulefiles/ $INSTALLROOT/etc/modulefiles
# prefer_system: .*
# prefer_system_check: |
#   printf "#include \"grpcpp/version_info.h\"\n" | cc -I$(brew --prefix grpc)/include -xc++ -std=c++20 - -c -o /dev/null
prepend_path:
  PKG_CONFIG_PATH: "$GRPC_ROOT/lib/pkgconfig"
---
#!/bin/bash -e
SONAME=so
case $ARCHITECTURE in
  osx*)
    SONAME=dylib
    [[ ! $OPENSSL_ROOT ]] && OPENSSL_ROOT=$(brew --prefix openssl@3)
    [[ ! $PROTOBUF_ROOT ]] && PROTOBUF_ROOT=$(brew --prefix protobuf)
    [[ ! $ABSEIL_ROOT ]] && ABSEIL_ROOT=$(brew --prefix abseil)
    [[ ! $RE2_ROOT ]] && RE2_ROOT=$(brew --prefix re2)
    # to avoid issues with rpath on mac
    extra_cmake_variables="-DCMAKE_INSTALL_RPATH=$INSTALLROOT/lib \
    -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=ON \
    -DCMAKE_SHARED_LINKER_FLAGS='-Wl,-undefined,dynamic_lookup' \
    -DCMAKE_EXE_LINKER_FLAGS='-Wl,-undefined,dynamic_lookup' \
    "
  ;;
esac

export CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF

# Build CMAKE_PREFIX_PATH without trailing colons from unset variables
CMAKE_PREFIX_PATH="$ABSEIL_ROOT/cmake:$PROTOBUF_ROOT/cmake${C_ARES_ROOT:+:$C_ARES_ROOT}"
[[ $C_ARES_ROOT ]] && CMAKE_PREFIX_PATH="$CMAKE_PREFIX_PATH:$C_ARES_ROOT"

# OpenSSL 4 returns const pointers from the X509 getters and has opaque ASN1_STRING types: patch a copy of the sources
rsync -a --delete --exclude '**/.git' "$SOURCEDIR/" ./src/
sed -i.deleteme -E -e 's/= (X509_get_subject_name|X509_get_issuer_name|X509_CRL_get_issuer)\(([a-z_]+)\);/= const_cast<X509_NAME*>(\1(\2));/' \
          -e 's/= X509_NAME_get_entry\(([a-z_, ]+)\);/= const_cast<X509_NAME_ENTRY*>(X509_NAME_get_entry(\1));/'                     \
          -e 's/= X509_NAME_ENTRY_get_data\(([a-z_]+)\);/= const_cast<ASN1_STRING*>(X509_NAME_ENTRY_get_data(\1));/'                  \
          -e 's/= X509_EXTENSION_get_data\((X509_(CRL_)?get_ext\([a-z_, ]+\))\);/= const_cast<ASN1_OCTET_STRING*>(X509_EXTENSION_get_data(\1));/' \
          -e 's/subject_alt_name->d\.iPAddress->length/ASN1_STRING_length(subject_alt_name->d.iPAddress)/'                           \
          -e 's/subject_alt_name->d\.iPAddress->data/ASN1_STRING_get0_data(subject_alt_name->d.iPAddress)/'                          \
       ./src/src/core/credentials/transport/tls/grpc_tls_crl_provider.cc ./src/src/core/tsi/ssl_transport_security.cc ./src/src/core/tsi/ssl_transport_security_utils.cc

cmake ./src                                                                                                \
  -G Ninja 					                                                                                \
  ${CXXSTD:+-DCMAKE_CXX_STANDARD=$CXXSTD}                                                                   \
  -DCMAKE_INSTALL_PREFIX=$INSTALLROOT                                                                       \
  -DCMAKE_PREFIX_PATH=$CMAKE_PREFIX_PATH                                                                    \
  -DCMAKE_IGNORE_PATH=/opt/homebrew/include                                                                 \
  -DgRPC_BUILD_TESTS=OFF                                                                                    \
  -DBUILD_SHARED_LIBS=ON                                                                                    \
  -DgRPC_SSL_PROVIDER=package                                                                               \
  -DgRPC_ZLIB_PROVIDER=package                                                                              \
  -DgRPC_GFLAGS_PROVIDER=package                                                                            \
  ${PROTOBUF_ROOT:+-DProtobuf_DIR=${PROTOBUF_ROOT}}                                                         \
  ${ABSEIL_ROOT:+-Dabsl_DIR=$ABSEIL_ROOT}                                                                   \
  ${C_ARES_ROOT:+-Dc-ares_DIR=$C_ARES_ROOT}                                                                 \
  ${RE2_ROOT:+-Dre2_DIR=$RE2_ROOT}                                                                          \
  -DgRPC_PROTOBUF_PROVIDER=package                                                                          \
  -DgRPC_ABSL_PROVIDER=package                                                                              \
  -DgRPC_BENCHMARK_PROVIDER=package                                                                         \
  -DgRPC_BUILD_GRPC_CSHARP_PLUGIN=OFF                                                                       \
  -DgRPC_BUILD_GRPC_OBJECTIVE_C_PLUGIN=OFF                                                                  \
  -DgRPC_BUILD_GRPC_PHP_PLUGIN=OFF                                                                          \
  -DgRPC_BUILD_GRPC_NODE_PLUGIN=OFF                                                                         \
  -DgRPC_BUILD_GRPC_CPP_PLUGIN=ON                                                                           \
  -DgRPC_BUILD_CSHARP_EXT=OFF                                                                               \
  -DgRPC_RE2_PROVIDER=package                                                                               \
  ${OPENSSL_ROOT:+-DOPENSSL_ROOT_DIR=$OPENSSL_ROOT}                                                         \
  ${OPENSSL_ROOT:+-DOpenSSL_ROOT="$OPENSSL_ROOT"}                                                           \
  ${OPENSSL_ROOT:+-DOPENSSL_INCLUDE_DIRS=$OPENSSL_ROOT/include}                                             \
  ${OPENSSL_ROOT:+-DOPENSSL_LIBRARIES=$OPENSSL_ROOT/lib/libssl.$SONAME;$OPENSSL_ROOT/lib/libcrypto.$SONAME} \
  -DgRPC_CARES_PROVIDER=package                                                                             \
  $extra_cmake_variables

cmake --build . -- ${JOBS:+-j$JOBS} install

case $ARCHITECTURE in
  osx*)
    # Add correct rpath to dylibs on Mac as long as there is no better way to
    # control rpath in the GRPC CMake
    # Add rpath to all libraries in lib and change their IDs to be absolute paths.
    find "$INSTALLROOT/lib" -name '*.dylib' -not -name '*ios*.dylib' \
         -exec install_name_tool -id '{}' '{}' \;
  ;;
esac


#ModuleFile
mkdir -p etc/modulefiles
alibuild-generate-module --bin --lib > etc/modulefiles/$PKGNAME
mkdir -p $INSTALLROOT/etc/modulefiles && rsync -a --delete etc/modulefiles/ $INSTALLROOT/etc/modulefiles
