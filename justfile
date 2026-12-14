# Build and run the non-live test suite. Live and Performance tests move real
# windows or load the machine, so they stay opt-in.
scratch := env_var_or_default("RELAY_SCRATCH", ".build")

default: verify

build:
    nice -n 15 swift build -j 2 --scratch-path {{scratch}}

test:
    nice -n 15 swift test -j 2 --scratch-path {{scratch}} --skip Live --skip Performance --no-parallel

verify: build test
