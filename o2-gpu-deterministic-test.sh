package: O2-GPU-deterministic-test
version: "1.0"
requires:
  - Vc
  - boost
  - fmt
  - ms_gsl
  - TBB
  - ROOT
  - ONNXRuntime
  - GLFW
  - gpu-system
  - xjalienfs
  - O2
build_requires:
  - CMake
  - Clang
  - ninja
  - alibuild-recipe-tools
license: GPL-3.0
force_rebuild: true
---
#!/bin/bash -e

# Caches kept in $WORK_DIR/BUILD between runs to speed up the test, set to 0 if the CI builder is short on disk space.
# Disabling one removes its default directory to free the space.
# Keep the standalone build directory and build incrementally (about 1.4 GB).
PERSISTENT_STANDALONE_BUILD=1
# Keep the RTC compilation results (up to 10 per backend and configuration, about 0.15 GB for CUDA, 0.4 GB for HIP, 0.5 GB for CPUDEVICE each).
RTC_CACHE=1

if [[ -n ${GPU_SYSTEM_ROOT:-} && -f $GPU_SYSTEM_ROOT/etc/gpu-features-available.sh ]]; then
  source $GPU_SYSTEM_ROOT/etc/gpu-features-available.sh
fi

if [[ -n ${O2GPUCI_BACKENDS:-} ]]; then
  read -r -a GPU_BACKENDS <<< "${O2GPUCI_BACKENDS//,/ }"
else
  GPU_BACKENDS=()
  [[ ${O2_GPU_CUDA_AVAILABLE:-0} == 1 ]] && GPU_BACKENDS+=(CUDA)
  [[ ${O2_GPU_ROCM_AVAILABLE:-0} == 1 ]] && GPU_BACKENDS+=(HIP)
fi

if [[ ${#GPU_BACKENDS[@]} == 0 ]]; then
  echo "O2-GPU-deterministic-test: no GPU backend selected or detected." >&2
  echo "Set O2GPUCI_BACKENDS='CUDA,HIP' in CI to require both production GPU backends." >&2
  exit 1
fi

# HACK to find O2 sources without depending on O2 as a dependency (and potentially building all of it as a consequence)
O2_SOURCEDIR=${O2GPUCI_O2_SOURCEDIR:-}
for SOURCE_CANDIDATE in "$WORK_DIR/../O2" "$ALIBUILD_CONFIG_DIR/../AliceO2"; do
  if [[ -z $O2_SOURCEDIR && -f $SOURCE_CANDIDATE/GPU/GPUTracking/Standalone/CMakeLists.txt ]]; then
    O2_SOURCEDIR=$SOURCE_CANDIDATE
  fi
done
if [[ -z $O2_SOURCEDIR && -d $WORK_DIR/SOURCES/O2 ]]; then
  O2_SOURCEDIR=$(find "$WORK_DIR/SOURCES/O2" -mindepth 2 -maxdepth 2 -type d \
    -exec test -f '{}/GPU/GPUTracking/Standalone/CMakeLists.txt' \; -print -quit 2>/dev/null || true)
fi
if [[ ! -f $O2_SOURCEDIR/GPU/GPUTracking/Standalone/CMakeLists.txt ]]; then
  echo "O2-GPU-deterministic-test: could not find the O2 source tree." >&2
  echo "Set O2GPUCI_O2_SOURCEDIR to the AliceO2 checkout used for this build." >&2
  exit 1
fi

TEST_DIR=$BUILDDIR/gpu-standalone-test
rm -Rf "$TEST_DIR"
mkdir -p "$TEST_DIR"

# Sample dataset: event + settings, calibration objects are recreated below.
# Download only the files used by this test, before spending time compiling.
DATA_DIR=${O2GPUCI_DATA_DIR:-}
if [[ -z $DATA_DIR ]]; then
  # JALIEN_TOKEN_CERT / JALIEN_TOKEN_KEY may be file paths, or the PEM content
  # itself (which is how the CI passes them). Content is written to private
  # files, so alien_cp always gets paths. aliBuild sources this recipe under
  # `set -x`, so tracing is off while the values are handled: otherwise the
  # private key would end up in the build log.
  case $- in *x*) TOKEN_XTRACE=1 ;; *) TOKEN_XTRACE= ;; esac
  set +x
  TOKEN_DIR="$BUILDDIR/gpu-standalone-test/token"
  (umask 077 && mkdir -p "$TOKEN_DIR")
  for TOKEN_VAR in JALIEN_TOKEN_CERT JALIEN_TOKEN_KEY; do
    TOKEN_VALUE=${!TOKEN_VAR:-}
    if [[ $TOKEN_VALUE == *"-----BEGIN "* ]]; then
      (umask 077 && printf '%s\n' "$TOKEN_VALUE" > "$TOKEN_DIR/$TOKEN_VAR.pem")
      export "$TOKEN_VAR=$TOKEN_DIR/$TOKEN_VAR.pem"
    elif [[ -z $TOKEN_VALUE || ! -f $TOKEN_VALUE || ! -r $TOKEN_VALUE ]]; then
      echo "O2-GPU-deterministic-test: set JALIEN_TOKEN_CERT and JALIEN_TOKEN_KEY to readable token files or to the PEM token content." >&2
      rm -Rf "$TOKEN_DIR"
      exit 1
    fi
  done
  unset TOKEN_VALUE
  if [[ -n $TOKEN_XTRACE ]]; then set -x; fi
  ALIEN_DATA_DIR=${O2GPUCI_ALIEN_DATA_DIR:-/alice/cern.ch/user/a/alienci/gpuci/events/pbpb-10}
  ALIEN_DATA_DIR=${ALIEN_DATA_DIR#alien://}
  if [[ $ALIEN_DATA_DIR != /* ]]; then
    echo "O2-GPU-deterministic-test: O2GPUCI_ALIEN_DATA_DIR must be an absolute ALIEN catalogue path." >&2
    exit 1
  fi
  DATA_DIR="$TEST_DIR/data"
  mkdir -p "$DATA_DIR"
  for F in event.0.dump settings.dump tpczslinkmapping.dump; do
    echo "O2-GPU-deterministic-test: downloading ${ALIEN_DATA_DIR%/}/$F"
    if ! alien_cp "alien://${ALIEN_DATA_DIR%/}/$F" "file://$DATA_DIR/$F"; then
      echo "O2-GPU-deterministic-test: ALIEN download failed for $F; check token validity, catalogue access and storage connectivity." >&2
      rm -Rf "$TOKEN_DIR"
      exit 1
    fi
  done
  # The token is only needed for the download; do not leave it in BUILDDIR.
  rm -Rf "$TOKEN_DIR"
fi
for F in event.0.dump settings.dump tpczslinkmapping.dump; do
  if [[ ! -s $DATA_DIR/$F ]]; then
    echo "O2-GPU-deterministic-test: $DATA_DIR/$F is missing or empty." >&2
    exit 1
  fi
done
DATA_DIR=$(cd "$DATA_DIR" && pwd -P)
echo "O2-GPU-deterministic-test: dataset ready at $DATA_DIR"

pushd "$TEST_DIR"

cp "$O2_SOURCEDIR/GPU/GPUTracking/Standalone/cmake/config.cmake" .
cat >> config.cmake <<'EoF'
set(GPUCA_BUILD_EVENT_DISPLAY 0)
set(GPUCA_DETERMINISTIC_MODE GPU)
set(GPUCA_DETERMINISTIC_NO_FTZ 1)
set(ENABLE_CUDA OFF)
set(ENABLE_HIP OFF)
set(ENABLE_OPENCL OFF)
set(ENABLE_CPUDEVICE 1)
EoF
# Same GPU architectures as for O2, from gpu-system (ALIBUILD_O2_FORCE_GPU_CUDA_ARCH / ALIBUILD_O2_FORCE_GPU_HIP_ARCH).
# RTC compiles for the same architectures. Without them the standalone default list is used.
if [[ -n ${O2_GPU_CUDA_AVAILABLE_ARCH:-} ]]; then
  echo "set(CUDA_COMPUTETARGET \"$O2_GPU_CUDA_AVAILABLE_ARCH\")" >> config.cmake
fi
if [[ -n ${O2_GPU_ROCM_AVAILABLE_ARCH:-} ]]; then
  echo "set(HIP_AMDGPUTARGET \"$O2_GPU_ROCM_AVAILABLE_ARCH\")" >> config.cmake
fi

# The standalone defaults use AUTO, which silently builds without a missing
# toolkit. Require each backend being tested so this fails at configure time.
for BACKEND in "${GPU_BACKENDS[@]}"; do
  case ${BACKEND^^} in
    CUDA) echo 'set(ENABLE_CUDA ON)' >> config.cmake ;;
    HIP) echo 'set(ENABLE_HIP ON)' >> config.cmake ;;
    *) echo "O2-GPU-deterministic-test: unsupported GPU backend $BACKEND." >&2; exit 1 ;;
  esac
done

standalone_configure() {
  rm -Rf "$STANDALONE_DIR/build" "$STANDALONE_DIR/install" "$STANDALONE_DIR/stamp"
  mkdir -p "$STANDALONE_DIR/build"
  cp config.cmake "$STANDALONE_DIR/build/"
  cmake -S "$O2_SOURCEDIR/GPU/GPUTracking/Standalone" -B "$STANDALONE_DIR/build" -DCMAKE_INSTALL_PREFIX="$STANDALONE_DIR/install"
}
standalone_build() {
  cmake --build "$STANDALONE_DIR/build" --target install -- ${JOBS:+-j $JOBS}
}

STANDALONE_DEFAULT_DIR=$WORK_DIR/BUILD/O2-GPU-deterministic-test-standalone
if [[ $PERSISTENT_STANDALONE_BUILD == 1 ]]; then
  # The standalone build directory is kept outside of BUILDDIR, so the next run builds incrementally (like the RTC cache below).
  # Most O2 changes do not touch the GPU code, then nothing is recompiled.
  # It is started from scratch when the O2 source directory, the configuration or a dependency changes
  # (the dependencies are identified by their install paths, *_ROOT, except O2 itself which the standalone build does not use).
  STANDALONE_DIR=${O2GPUCI_STANDALONE_BUILD_DIR:-$STANDALONE_DEFAULT_DIR}
  mkdir -p "$STANDALONE_DIR"
  # Only one test at a time can use the build directory
  exec 9> "$STANDALONE_DIR/lock"
  flock 9
  {
    echo "O2 sources: $O2_SOURCEDIR"
    env | grep -E '^[A-Za-z0-9_]+_ROOT=' | grep -v '^O2_ROOT=' | sort
    cat config.cmake
  } > standalone-stamp

  if [[ -f $STANDALONE_DIR/stamp ]] && cmp -s standalone-stamp "$STANDALONE_DIR/stamp"; then
    echo "O2-GPU-deterministic-test: incremental standalone build in $STANDALONE_DIR"
    # Remove the stamp while building, a failed or interrupted build starts from scratch next time
    rm -f "$STANDALONE_DIR/stamp"
    if ! standalone_build; then
      # Do not fail on a broken build directory, a real compilation error fails again from scratch
      echo "O2-GPU-deterministic-test: incremental standalone build failed, building from scratch"
      standalone_configure
      standalone_build
    fi
  else
    echo "O2-GPU-deterministic-test: new standalone build in $STANDALONE_DIR"
    [[ -f $STANDALONE_DIR/stamp ]] && diff "$STANDALONE_DIR/stamp" standalone-stamp || true
    standalone_configure
    standalone_build
  fi
  cp standalone-stamp "$STANDALONE_DIR/stamp"
else
  rm -Rf "$STANDALONE_DEFAULT_DIR"
  # Build inside TEST_DIR, removed at the end
  STANDALONE_DIR=$TEST_DIR/standalone
  standalone_configure
  standalone_build
fi

CA=$STANDALONE_DIR/install/ca

# Debug output options of a run, argument: debug level (6 or 0)
debug_args() {
  if [[ $1 == 6 ]]; then
    echo "--debug 6 --PROCdebugDumpChecksum"
  else
    echo "--debug $1 --PROCdebugDumpFinal --PROCdebugDumpChecksum"
  fi
}

# Arguments: label, --gpuType, RTC (0/1), debug level (6 or 0)
print_reproduction()
{
  local LABEL=$1 GPUTYPE=$2 RTC=$3 DEBUG=$4
  local F
  echo "O2-GPU-deterministic-test: local reproduction instructions ($LABEL):"
  echo "# Use the same O2 source revision and standalone build settings:"
  echo "# GPUCA_DETERMINISTIC_MODE=GPU, GPUCA_DETERMINISTIC_NO_FTZ=1, ENABLE_CPUDEVICE=1, and the tested GPU backend enabled."
  echo "# CI executable retained inside the build container: $CA"
  cat <<'EoF'
# Run in a fresh directory containing ./ca and its shared libraries, with the
# required libraries and xjalienfs environment loaded and valid ALIEN credentials.
# Create calibration objects first; download settings and link mapping afterwards.
./ca --recreateTrivialCalibObjects --noEvents --gpuType CPU
EoF
  for F in event.0.dump settings.dump tpczslinkmapping.dump; do
    if [[ -n ${O2GPUCI_DATA_DIR:-} ]]; then
      printf 'cp -- %q ./%s\n' "$DATA_DIR/$F" "$F"
    else
      printf 'alien_cp %q "file://$PWD/%s"\n' "alien://${ALIEN_DATA_DIR%/}/$F" "$F"
    fi
  done
  echo "./ca -e . --absoluteEventsDir -c --gpuType CPU $(debug_args "$DEBUG") --seed 0"
  if [[ $GPUTYPE != CPU ]]; then
    local RTC_ARG=
    [[ $RTC == 1 ]] && RTC_ARG=" --RTCenable"
    printf './ca -e . --absoluteEventsDir -g --gpuType %q %s --seed 0%s\n' "$GPUTYPE" "$(debug_args "$DEBUG")" "$RTC_ARG"
  fi
}

# Trivial calibration objects, so we do not depend on dumped ones (which can break).
# The flag writes them to the current directory, and a normal run reads them from there.
# Use: o2-gpu-standalone-benchmark from O2 to also re-generate matlut.dump and tpczslinkmapping.dump (not possible with just ./ca)
# The trivial TPCZSLinkMapping is empty and would break decoding of link-based ZS, so take it from the dataset (as well as the settings).
mkdir -p calib
if ! (cd calib && o2-gpu-standalone-benchmark --recreateTrivialCalibObjects --noEvents --gpuType CPU); then
  echo "O2-GPU-deterministic-test: calibration generation failed." >&2
  print_reproduction CPU CPU 0 6
  exit 1
fi
rm -f calib/settings.dump

# RTC cache outside of the build folder, so it survives rebuilds of this package (it is removed and the build hash changes
# with every O2 commit). A cache file is only used if the RTC source, parameters, command line and compiler versions match.
RTC_CACHE_DEFAULT_DIR=$WORK_DIR/BUILD/O2-GPU-deterministic-test-rtccache
if [[ $RTC_CACHE == 1 ]]; then
  RTC_CACHE_DIR=${O2GPUCI_RTC_CACHE_DIR:-$RTC_CACHE_DEFAULT_DIR}
  mkdir -p "$RTC_CACHE_DIR"
else
  rm -Rf "$RTC_CACHE_DEFAULT_DIR"
fi

# Debug level 6 with --PROCdebugDumpChecksum computes a SHA1 of the CPU / GPU comparable debug output (clusters, tracks, hex floats)
# on the fly and logs it ("Debug hash: ...") instead of writing the full dump.
# Debug level 6 runs everything serially and dumps the intermediate results of every step. All variants are also run with
# --debug 0, with the normal parallel processing (multiple streams, overlapping transfers and kernels, multithreaded CPU),
# and --PROCdebugDumpFinal, which dumps only the final output (clusters, tracks, compressed clusters).
# The two dumps differ, so each debug level is compared with the CPU run at the same level.
# With RTC (--RTCenable), the GPU kernels are recompiled at startup, with constants folded in as constexpr.
# In deterministic mode the RTC compilation uses the deterministic code and no fast math (rtc.deterministic is set automatically).

# Arguments: label, --gpuType, RTC (0/1), debug level (6 or 0)
run_backend() {
  local LABEL=$1 GPUTYPE=$2 RTC=$3 DEBUG=$4
  local RUNDIR=run-$LABEL
  rm -Rf "$RUNDIR"
  mkdir -p "$RUNDIR"
  ln -s "$PWD"/calib/*.dump "$RUNDIR"
  ln -s "$DATA_DIR"/{event.0,settings}.dump "$RUNDIR"
  local ARGS=(-g)
  [[ $GPUTYPE == CPU ]] && ARGS=(-c)
  if [[ $RTC == 1 ]]; then
    ARGS+=(--RTCenable)
    [[ $RTC_CACHE == 1 ]] && ARGS+=(--RTCcacheOutput --RTCTECHcacheFolder "$RTC_CACHE_DIR")
    # RTC runs one compiler per kernel in parallel, up to the number of host threads (default: all cores).
    # Limit it like the build (aliBuild -j), each compilation can take about 0.5 GB.
    [[ -n ${JOBS:-} ]] && ARGS+=(--PROCnHostThreads "$JOBS")
  fi
  local DEBUG_ARGS
  read -r -a DEBUG_ARGS <<< "$(debug_args "$DEBUG")"
  local LOG
  LOG=$(cd "$RUNDIR" && "$CA" -e . --absoluteEventsDir "${ARGS[@]}" --gpuType "$GPUTYPE" "${DEBUG_ARGS[@]}" --seed 0 2>&1) || {
    echo "O2-GPU-deterministic-test: $LABEL run failed:" >&2
    tail -n 50 <<< "$LOG" >&2
    print_reproduction "$LABEL" "$GPUTYPE" "$RTC" "$DEBUG"
    exit 1
  }
  # Make sure the run used RTC kernels (compiled now or from the cache), and did not silently use the precompiled ones.
  if [[ $RTC == 1 ]]; then
    if grep -q "Using RTC cache file" <<< "$LOG"; then
      echo "O2-GPU-deterministic-test: $LABEL RTC kernels loaded from cache $RTC_CACHE_DIR"
    elif grep -q "RTC Compilation finished" <<< "$LOG"; then
      echo "O2-GPU-deterministic-test: $LABEL RTC kernels compiled, $(sed -n 's/.*RTC Compilation finished (\([0-9.]*\) seconds).*/\1/p' <<< "$LOG" | tail -n 1) seconds"
    else
      echo "O2-GPU-deterministic-test: $LABEL run did not report an RTC compilation or cache use" >&2
      tail -n 50 <<< "$LOG" >&2
      print_reproduction "$LABEL" "$GPUTYPE" "$RTC" "$DEBUG"
      exit 1
    fi
  fi
  HASH=$(sed -n 's/.*Debug hash: *\([0-9a-fA-F]\{1,\}\).*/\1/p' <<< "$LOG" | tail -n 1)
  if [[ -z $HASH ]]; then
    echo "O2-GPU-deterministic-test: $LABEL run did not print a debug hash" >&2
    tail -n 50 <<< "$LOG" >&2
    print_reproduction "$LABEL" "$GPUTYPE" "$RTC" "$DEBUG"
    exit 1
  fi
  echo "O2-GPU-deterministic-test: $LABEL hash $HASH"
}

FAILED=0
for DEBUG in 6 0; do
  run_backend CPU-debug$DEBUG CPU 0 "$DEBUG"
  CPU_HASH=$HASH
  # CPUDEVICE runs the CPU kernels on the host, but through the device code path of the GPU backends
  # (separate device memory and copies, kernel launches in streams with events). It needs no GPU, so it always runs.
  for BACKEND in CPUDEVICE "${GPU_BACKENDS[@]}"; do
    BACKEND=${BACKEND^^}
    # Run each backend with the precompiled kernels and with RTC.
    for RTC in 0 1; do
      LABEL=$BACKEND
      [[ $RTC == 1 ]] && LABEL+=-RTC
      LABEL+=-debug$DEBUG
      run_backend "$LABEL" "$BACKEND" "$RTC" "$DEBUG"
      if [[ $HASH == "$CPU_HASH" ]]; then
        echo "O2-GPU-deterministic-test: $LABEL output is bit identical to CPU"
      else
        echo "O2-GPU-deterministic-test: $LABEL output differs from CPU ($HASH vs $CPU_HASH)" >&2
        print_reproduction "$LABEL" "$BACKEND" "$RTC" "$DEBUG"
        FAILED=1
      fi
    done
  done
done
if [[ $FAILED != 0 ]]; then
  exit 1
fi

popd
rm -Rf "$TEST_DIR"

# Dummy modulefile
mkdir -p "$INSTALLROOT/etc/modulefiles"
alibuild-generate-module > "$INSTALLROOT/etc/modulefiles/$PKGNAME"
