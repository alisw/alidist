package: pocl
version: "v7.2"
tag: v7.2
source: https://github.com/pocl/pocl
license: MIT
requires:
  - "GCC-Toolchain:(?!osx)"
  - Clang
  - OpenCL
prepend_path:
  OCL_ICD_FILENAMES: "$POCL_ROOT/lib/libpocl.so" # Register pocl with the OpenCL ICD loader in addition to the system ICDs (OCL_ICD_VENDORS would replace them)
build_requires:
  - CMake
  - ninja
  - alibuild-recipe-tools
---
#!/bin/bash -e
# Portable CPU OpenCL implementation, for OpenCL tests without GPU.
# Conformance mode off: it would disable cl_khr_fp16 and further extensions.
# Our Clang has clang / llvm-spirv in bin-safe and only static LLVM libraries.
# pocl's ICD loader detection fails for our Khronos loader (no ocl-icd, empty version from pkg-config) and then silently
# builds pocl as libOpenCL.so instead of an ICD: skip it and pass the result.
# The optional builtin kernels (libjpeg-turbo, OpenCV, ONNXRuntime) are not needed and must not be picked up from the system.
cmake "$SOURCEDIR" -GNinja                                        \
      -DCMAKE_INSTALL_PREFIX="$INSTALLROOT"                       \
      -DCMAKE_BUILD_TYPE=Release                                  \
      -DCMAKE_INSTALL_LIBDIR=lib                                  \
      -DENABLE_LLVM=ON                                            \
      -DSTATIC_LLVM=ON                                            \
      -DWITH_LLVM_CONFIG="$CLANG_ROOT/bin/llvm-config"            \
      -DHOST_CLANG="$CLANG_ROOT/bin-safe/clang"                   \
      -DHOST_CLANGXX="$CLANG_ROOT/bin-safe/clang++"               \
      -DHOST_LLVM_SPIRV="$CLANG_ROOT/bin-safe/llvm-spirv"         \
      -DENABLE_SPIRV=ON                                           \
      -DENABLE_CONFORMANCE=OFF                                    \
      -DENABLE_ICD=ON                                             \
      -DDEFAULT_ENABLE_ICD=ON                                     \
      -DHAVE_OCL_ICD=0                                            \
      -DHAVE_OCL_ICD_30_COMPATIBLE=1                              \
      -DOPENCL_LIBDIR="$OPENCL_ROOT/lib"                          \
      -DOPENCL_LIBRARIES="$OPENCL_ROOT/lib/libOpenCL.so"          \
      -DPOCL_ICD_ABSOLUTE_PATH=ON                                 \
      -DINSTALL_OPENCL_HEADERS=OFF                                \
      -DENABLE_POCL_BUILDING=ON                                   \
      -DKERNELLIB_HOST_CPU_VARIANTS=distro                        \
      -DENABLE_HWLOC=OFF                                          \
      -DENABLE_CUDA=OFF                                           \
      -DENABLE_HSA=OFF                                            \
      -DENABLE_LEVEL0=OFF                                         \
      -DENABLE_ALMAIF_DEVICE=OFF                                  \
      -DENABLE_REMOTE_CLIENT=OFF                                  \
      -DENABLE_REMOTE_SERVER=OFF                                  \
      -DENABLE_IPO=OFF                                            \
      -DHARDENING_ENABLE=OFF                                      \
      -DENABLE_EXAMPLES=OFF                                       \
      -DENABLE_TESTS=OFF                                          \
      -DCMAKE_DISABLE_FIND_PACKAGE_LIBJPEG_TURBO=ON               \
      -DCMAKE_DISABLE_FIND_PACKAGE_OpenCV=ON                      \
      -DCMAKE_DISABLE_FIND_PACKAGE_onnxruntime=ON                 \
      -DOpenCL_ROOT="$OPENCL_ROOT"
cmake --build . --target install ${JOBS:+-- -j$JOBS}
[[ -e "$INSTALLROOT/lib/libpocl.so" && ! -e "$INSTALLROOT/lib/libOpenCL.so" ]] # pocl must be built as ICD

# Modulefile
MODULEDIR="${INSTALLROOT}/etc/modulefiles"
MODULEFILE="${MODULEDIR}/${PKGNAME}"
mkdir -p "$MODULEDIR"
alibuild-generate-module --bin --lib --cmake > "$MODULEFILE"
cat >> "$MODULEFILE" <<EoF
# Register pocl with the OpenCL ICD loader in addition to the system ICDs (OCL_ICD_VENDORS would replace them)
prepend-path OCL_ICD_FILENAMES \$PKG_ROOT/lib/libpocl.so
EoF
