package: libwebsockets
version: "%(tag_basename)s"
tag: "v4.3.4"
source: https://github.com/warmcat/libwebsockets
requires:
  - libuv
license: MIT
build_requires:
  - CMake
  - "GCC-Toolchain:(?!osx)"
  - "OpenSSL:(?!osx)"
  - ninja
  - alibuild-recipe-tools
# On Mac, Brew's libwebsockets loads Brew's Python, which confuses ROOT.
prefer_system: "(?!osx_)"
prefer_system_check: |
  #!/bin/bash -e
  cc -c -xc - -o /dev/null <<\EOF
  #if !__has_include(<lws_config.h>)
  #error "Cannot find libwebsocket"
  #endif
  EOF
  cc -c -xc - -o /dev/null <<\EOF
  #include <lws_config.h>
  #if LWS_LIBRARY_VERSION_NUMBER < 4000000
  #error "JAliEn-ROOT requires libwebsockets >= 4.0 but lesser version was detected"
  #endif
  EOF
---
#!/bin/bash -e
SONAME=so
EXCLUDE=
case $ARCHITECTURE in
  osx*)
    SONAME=dylib
    EXCLUDE="/opt/homebrew/include"
    [[ -z "$LIBUV_REVISION" ]] && LIBUV_ROOT=$(brew --prefix libuv)
    : "${OPENSSL_ROOT:=$(brew --prefix openssl@3)}" ;;
esac

mkdir -p srcdir
rsync -a --delete --exclude '**/.git' $SOURCEDIR/ ./srcdir/
if [[ "${ARCHITECTURE}" =~ ^slc7 ]]; then
  sed -i.deleteme 's/^.*LWS_HAVE_LINUX_IPV6_H.*$/set(LWS_HAVE_LINUX_IPV6_H 0)/' ./srcdir/CMakeLists.txt
fi
# OpenSSL 4 has opaque ASN1_STRING types: use the accessors (available since OpenSSL 1.1.0)
sed -i.deleteme -e 's/(const char \*)as->data/(const char *)ASN1_STRING_get0_data(as)/'                          \
       -e 's/(const unsigned char \*)val->data/(const unsigned char *)ASN1_STRING_get0_data(val)/'      \
       -e 's/val->length/ASN1_STRING_length(val)/' ./srcdir/lib/tls/openssl/openssl-x509.c
SOURCEDIR2="./srcdir/"

cmake $SOURCEDIR2                                                   \
      -GNinja                                                       \
      -DCMAKE_C_FLAGS_RELEASE="-Wno-error"                          \
      -DCMAKE_INSTALL_PREFIX="$INSTALLROOT"                         \
      -DCMAKE_BUILD_TYPE=RELEASE                                    \
      -DLWS_WITH_STATIC=ON                                          \
      -DLWS_WITH_SHARED=OFF                                         \
      -DLWS_WITH_IPV6=ON                                            \
      -DLWS_WITH_ZLIB=OFF                                           \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5                            \
      ${OPENSSL_ROOT:+-DOPENSSL_EXECUTABLE=$OPENSSL_ROOT/bin/openssl} \
      ${OPENSSL_ROOT:+-DOPENSSL_ROOT_DIR=$OPENSSL_ROOT}             \
      ${OPENSSL_ROOT:+-DOPENSSL_INCLUDE_DIRS=$OPENSSL_ROOT/include} \
      ${OPENSSL_ROOT:+-DOPENSSL_LIBRARIES=$OPENSSL_ROOT/lib/libssl.$SONAME;$OPENSSL_ROOT/lib/libcrypto.$SONAME}     \
      ${OPENSSL_ROOT:+-DLWS_OPENSSL_INCLUDE_DIRS=$OPENSSL_ROOT/include}                                             \
      ${OPENSSL_ROOT:+-DLWS_OPENSSL_LIBRARIES=$OPENSSL_ROOT/lib/libssl.$SONAME;$OPENSSL_ROOT/lib/libcrypto.$SONAME} \
      ${EXCLUDE:+-DCMAKE_IGNORE_PATH=${EXCLUDE}}                       \
      -DLWS_WITH_LIBUV=ON                                              \
      ${LIBUV_ROOT:+-DLIBUV_INCLUDE_DIRS=${LIBUV_ROOT}/include}        \
      ${LIBUV_ROOT:+-DLIBUV_LIBRARIES=${LIBUV_ROOT}/lib/libuv.$SONAME} \
      -DLWS_HAVE_OPENSSL_ECDH_H=OFF                                    \
      -DLWS_WITHOUT_TESTAPPS=ON
cmake --build . --target install ${JOBS+-j $JOBS}
rm -rf $INSTALLROOT/share

# Modulefile
mkdir -p etc/modulefiles
alibuild-generate-module --lib --bin > etc/modulefiles/$PKGNAME
mkdir -p $INSTALLROOT/etc/modulefiles && rsync -a --delete etc/modulefiles/ $INSTALLROOT/etc/modulefiles
