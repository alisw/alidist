package: cgal
version: "%(tag_basename)s"
tag: v6.1.4
source: https://github.com/alisw/cgal
requires:
  - boost
license: GPL-3.0
build_requires:
  - GMP
  - MPFR
  - CMake
---
#!/bin/bash -e
# CGAL is header-only: nothing to compile, install headers, CMake config and scripts.
cmake "$SOURCEDIR" \
      -DCMAKE_INSTALL_PREFIX:PATH="${INSTALLROOT}" \
      -DCMAKE_INSTALL_LIBDIR:PATH="lib" \
      -DCMAKE_BUILD_TYPE=Release
cmake --build . --target install

if [[ ${ALIBUILD_ARCHITECTURE} = osx* ]]; then
  echo "" | cc -o $INSTALLROOT/lib/libCGAL.dylib -dynamiclib -x c++ -
else
  echo "" | gcc -o $INSTALLROOT/lib/libCGAL.so -shared -x c++ -
fi

# Modulefile
MODULEDIR="$INSTALLROOT/etc/modulefiles"
MODULEFILE="$MODULEDIR/$PKGNAME"
mkdir -p "$MODULEDIR"
cat > "$MODULEFILE" <<EoF
#%Module1.0
proc ModulesHelp { } {
  global version
  puts stderr "ALICE Modulefile for $PKGNAME $PKGVERSION-@@PKGREVISION@$PKGHASH@@"
}
set version $PKGVERSION-@@PKGREVISION@$PKGHASH@@
module-whatis "ALICE Modulefile for $PKGNAME $PKGVERSION-@@PKGREVISION@$PKGHASH@@"
# Dependencies
module load BASE/1.0 ${BOOST_REVISION:+boost/$BOOST_VERSION-$BOOST_REVISION}
# Our environment
set CGAL_ROOT \$::env(BASEDIR)/$PKGNAME/\$version
setenv CGAL_ROOT \$CGAL_ROOT
prepend-path PATH \$CGAL_ROOT/bin
prepend-path LD_LIBRARY_PATH \$CGAL_ROOT/lib
EoF
