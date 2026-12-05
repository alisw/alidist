package: uriparser
version: "v1.0.3"
tag: uriparser-1.0.3
license: BSD-3-Clause
source: https://github.com/uriparser/uriparser
build_requires:
  - "GCC-Toolchain:(?!osx)"
  - alibuild-recipe-tools
  - CMake
  - ninja
---
cmake "$SOURCEDIR" -GNinja                    \
      -DCMAKE_INSTALL_PREFIX="$INSTALLROOT"   \
      -DCMAKE_INSTALL_LIBDIR=lib              \
      -DCMAKE_BUILD_TYPE=Release              \
      -DBUILD_SHARED_LIBS=ON                  \
      -DURIPARSER_BUILD_DOCS=OFF              \
      -DURIPARSER_BUILD_TESTS=OFF             \
      -DURIPARSER_BUILD_TOOLS=OFF
cmake --build . --target install ${JOBS:+-- -j$JOBS}

mkdir -p etc/modulefiles
alibuild-generate-module --lib --cmake > etc/modulefiles/$PKGNAME
mkdir -p $INSTALLROOT/etc/modulefiles && rsync -a --delete etc/modulefiles/ $INSTALLROOT/etc/modulefiles
