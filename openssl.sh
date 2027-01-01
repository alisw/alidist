package: OpenSSL
version: v4.1.0
tag: openssl-4.1.0
license: Apache-2.0
source: https://github.com/openssl/openssl
prefer_system: .*
prefer_system_check: |
  #!/bin/bash -e
  case $(uname) in
    Darwin) prefix=$(brew --prefix openssl@3); [ -d "$prefix" ] ;;
    *) prefix= ;;
  esac
  cc -x c - ${prefix:+"-I$prefix/include"} -c -o /dev/null <<\EOF
  #include <openssl/bio.h>
  #include <openssl/opensslv.h>
  #if OPENSSL_VERSION_NUMBER < 0x30000000L
  #error "System's OpenSSL cannot be used: we need OpenSSL >= 3.0. We are going to compile our own version."
  #endif
  int main() { }
  EOF
build_requires:
  - zlib
  - alibuild-recipe-tools
  - "GCC-Toolchain:(?!osx)"
prepend_path:
  PKG_CONFIG_PATH: "$OPENSSL_ROOT/lib/pkgconfig"
---
#!/bin/bash -e

rsync -av --delete --exclude="**/.git" "$SOURCEDIR/" .

./config --prefix="$INSTALLROOT"                   \
         --openssldir="$INSTALLROOT/etc/ssl"       \
         --libdir=lib                              \
         zlib                                      \
         no-idea                                   \
         no-mdc2                                   \
         no-rc5                                    \
         no-asm                                    \
         no-docs                                   \
         shared                                    \
         -fno-strict-aliasing                      \
         -L"$INSTALLROOT/lib"                      \
         -Wa,--noexecstack
make depend
make  # don't ever try to build in multicore
make install_sw # no not install man pages

# Remove static libraries and pkgconfig
rm -rf "$INSTALLROOT"/lib/*.a

# Modulefile
MODULEDIR="$INSTALLROOT/etc/modulefiles"
MODULEFILE="$MODULEDIR/$PKGNAME"

mkdir -p "$MODULEDIR"
alibuild-generate-module --lib --bin > "$MODULEFILE"
cat << EOF >> "$MODULEFILE"
prepend-path ROOT_INCLUDE_PATH \$PKG_ROOT/include
EOF
mkdir -p "$INSTALLROOT/etc/modulefiles"
rsync -a --delete  "$MODULEDIR/" "$INSTALLROOT/etc/modulefiles"
