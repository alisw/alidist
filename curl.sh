package: curl
version: "8.23.0"
tag: curl-8_23_0
license: curl
source: https://github.com/curl/curl.git
prepend_path:
  PKG_CONFIG_PATH: "$CURL_ROOT/lib/pkgconfig"
build_requires:
  - "OpenSSL:(?!osx)"
  - alibuild-recipe-tools
---
#!/bin/bash -e

if [[ $ARCHITECTURE = osx* ]]; then
  OPENSSL_ROOT=$(brew --prefix openssl@3)
else
  ${OPENSSL_ROOT:+env LDFLAGS=-Wl,-R$OPENSSL_ROOT/lib}
fi
rsync -a --chmod=ug=rwX  --delete --exclude="**/.git" --delete-excluded $SOURCEDIR/ .

sed -i.deleteme 's/CPPFLAGS="$CPPFLAGS $SSL_CPPFLAGS"/CPPFLAGS="$SSL_CPPFLAGS $CPPFLAGS"/' m4/curl-openssl.m4
sed -i.deleteme 's/LDFLAGS="$LDFLAGS $SSL_LDFLAGS"/LDFLAGS="$SSL_LDFLAGS $LDFLAGS"/' m4/curl-openssl.m4

autoreconf -fi
./configure --prefix=$INSTALLROOT --disable-ldap --with-openssl${OPENSSL_ROOT:+=$OPENSSL_ROOT} --disable-static --without-libpsl
make ${JOBS:+-j$JOBS}
make install

# Modulefile
mkdir -p etc/modulefiles
alibuild-generate-module --bin --lib --root > etc/modulefiles/$PKGNAME
mkdir -p $INSTALLROOT/etc/modulefiles && rsync -a --delete etc/modulefiles/ $INSTALLROOT/etc/modulefiles
