package: O2-GPU-test
version: "1.0"
requires:
  - O2
  - ONNXRuntime
  - SOFIE
  - gpu-system
build_requires:
  - alibuild-recipe-tools
license: GPL-3.0
force_rebuild: true
---
#!/bin/bash -e

if [[ -n ${GPU_SYSTEM_ROOT:-} && -f $GPU_SYSTEM_ROOT/etc/gpu-features-available.sh ]]; then
  source $GPU_SYSTEM_ROOT/etc/gpu-features-available.sh
fi

rm -Rf $BUILDDIR/gpu-test
mkdir $BUILDDIR/gpu-test
pushd $BUILDDIR/gpu-test

if [[ -n ${O2GPUCI_BACKENDS:-} ]]; then
  read -r -a GPU_BACKENDS <<< "${O2GPUCI_BACKENDS//,/ }"
else
  GPU_BACKENDS=()
  [[ ${O2_GPU_CUDA_AVAILABLE:-0} == 1 ]] && GPU_BACKENDS+=(CUDA)
  [[ ${O2_GPU_ROCM_AVAILABLE:-0} == 1 ]] && GPU_BACKENDS+=(HIP)
fi

if [[ ${#GPU_BACKENDS[@]} == 0 ]]; then
  echo "O2-GPU-test: no GPU backend selected or detected." >&2
  exit 1
fi

for BACKEND in "${GPU_BACKENDS[@]}"; do
  o2-gpu-standalone-benchmark --noEvents -g --gpuType "${BACKEND^^}"
done

popd
rm -Rf $BUILDDIR/gpu-test

# Run the ONNXRuntime inference test installed by O2.
"$O2_ROOT/share/test/onnxruntime-inference/run-ci-onnxruntime-inference-test.sh"

# Run the SOFIE GPU inference test installed by O2.
"$O2_ROOT/share/test/sofie-inference/run-ci-sofie-inference-test.sh"

# Dummy modulefile
mkdir -p $INSTALLROOT/etc/modulefiles
alibuild-generate-module > $INSTALLROOT/etc/modulefiles/$PKGNAME
