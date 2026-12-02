#!/bin/bash
set -euo pipefail

# Source archives are part of this repository. Nothing is downloaded here.
# Commit IDs, origin URLs and licenses are documented in vendor/sources.json.
vendor_dir=$(realpath "${1:?Usage: extract-hmi-sources.sh VENDOR_DIR OUTPUT_DIR}")
output_dir=$(realpath -m "${2:?Usage: extract-hmi-sources.sh VENDOR_DIR OUTPUT_DIR}")

cd "$vendor_dir"
sha256sum --strict --check SHA256SUMS

extract() {
    local archive=$1 destination=$2
    mkdir -p "$output_dir/$destination"
    tar --extract --gzip --file "$vendor_dir/archives/$archive" \
        --directory "$output_dir/$destination" --strip-components=1 \
        --no-same-owner --no-same-permissions
}

extract ot-sim-9dc33047ff9fb474e61c8931c7dac7bf98df38ef.tar.gz ot-sim
extract cppzmq-dd663fafd830466d34cba278c2cfd0f92eb67614.tar.gz ot-sim/src/c++/deps/cppzmq
extract fmt-b6f4ceaed0a0a24ccf575fab6c56dd50ccf6f1a9.tar.gz ot-sim/src/c++/deps/fmt
extract json-4f8fba14066156b73f1189a2b8bd568bde5284c5.tar.gz ot-sim/src/c++/deps/json
extract opendnp3-26b4c01e4839bbbda8866655e086471c4917ee53.tar.gz ot-sim/src/c++/deps/opendnp3
extract asio-a304654bc68a15df0bca038114a4ace020a39aed.tar.gz deps/asio
extract exe4cpp-fb878a4de598ba9d6e4338afebf83f96e03af1b8.tar.gz deps/exe4cpp
extract ser4cpp-3c449734dc530a8f465eb0982de29165cc4e23d5.tar.gz deps/ser4cpp

# Keep redistribution notices in the resulting HMI image as well as the archives.
mkdir -p "$output_dir/licenses"
cp "$output_dir/ot-sim/COPYING" "$output_dir/licenses/ot-sim-COPYING"
cp "$output_dir/ot-sim/src/c++/deps/cppzmq/LICENSE" "$output_dir/licenses/cppzmq-LICENSE"
cp "$output_dir/ot-sim/src/c++/deps/fmt/LICENSE.rst" "$output_dir/licenses/fmt-LICENSE.rst"
cp "$output_dir/ot-sim/src/c++/deps/json/LICENSE.MIT" "$output_dir/licenses/json-LICENSE.MIT"
cp "$output_dir/ot-sim/src/c++/deps/opendnp3/LICENSE" "$output_dir/licenses/opendnp3-LICENSE"
cp "$output_dir/deps/asio/asio/LICENSE_1_0.txt" "$output_dir/licenses/asio-LICENSE_1_0.txt"
cp "$output_dir/deps/exe4cpp/LICENSE" "$output_dir/licenses/exe4cpp-LICENSE"
cp "$output_dir/deps/ser4cpp/LICENSE" "$output_dir/licenses/ser4cpp-LICENSE"
