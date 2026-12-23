GO ?= go
PYTHON ?= python3
TINYGO ?= tinygo
TINYFLAGS = -target=wasm -buildmode=c-shared -tags=purego -no-debug -opt=2
NPM_FILE = veps-phash-$(shell node -p "require('./package.json').version").tgz
OUT ?= build/demo
TRAIN_DIR ?= build/training
FORMAL_SRC = formal/lean-toolchain formal/lakefile.toml formal/lake-manifest.json formal/*.lean formal/VePS/*.lean

.PHONY: all test prove wasm browser-test train training-test trained-demo package release pack-test
all:
	mkdir -p build
	$(GO) build -trimpath -buildvcs=false -o build/ ./cmd/hash ./cmd/witness ./cmd/prove ./cmd/verify

test:
	$(GO) vet ./...
	$(GO) test ./...

prove: all
	build/prove assets/model.bin $(OUT) testdata/0/input.chw testdata/1/input.chw

train:
	PYTHON=$(PYTHON) sh tools/train.sh --out $(TRAIN_DIR)

training-test:
	$(PYTHON) -m unittest training.test_training

# Compile a separate, pinned set of tools for the new model.
trained-demo:
	$(PYTHON) -m training.gnark --run $(TRAIN_DIR) --backend gnark
	$(TRAIN_DIR)/bin/prove $(TRAIN_DIR)/model.bin $(TRAIN_DIR)/proofs testdata/0/input.chw
	$(TRAIN_DIR)/bin/verify $(TRAIN_DIR)/proofs/vk.bin $(TRAIN_DIR)/proofs/0 $(TRAIN_DIR)/proofs/0/hash.bin

wasm:
	mkdir -p build
	$(TINYGO) build $(TINYFLAGS) -o build/hash.wasm ./cmd/wasmhash
	$(TINYGO) build $(TINYFLAGS) -o build/witness.wasm ./cmd/wasmwitness
	sh tools/build-verify.sh $(TINYGO) build $(TINYFLAGS) -o build/verify.wasm ./cmd/wasmverify
	cp "$$($(TINYGO) env TINYGOROOT)/targets/wasm_exec.js" build/
	TINYGO=$(TINYGO) sh tools/notices.sh >build/THIRD_PARTY.txt
	gzip -n -6 -c assets/model.bin >build/model.bin.gz

browser-test: wasm
	node web/test.mjs

package: browser-test
	$(MAKE) pack-test

pack-test:
	npm pack --pack-destination build
	sh tools/test-package.sh build/$(NPM_FILE)

release: all package
	test "$$($(GO) env GOOS)/$$($(GO) env GOARCH)" = linux/amd64
	mkdir -p build/release
	cp build/$(NPM_FILE) build/release/
	tar -czf build/release/veps-linux-amd64.tar.gz LICENSE README.md docs $(FORMAL_SRC) testdata assets/model.bin assets/bounds.json build/THIRD_PARTY.txt build/hash build/verify build/prove build/witness
	tar -czf build/release/veps-web.tar.gz LICENSE README.md docs $(FORMAL_SRC) web testdata build/THIRD_PARTY.txt build/wasm_exec.js build/model.bin.gz build/hash.wasm build/verify.wasm build/witness.wasm
	cd build/release && sha256sum $(NPM_FILE) veps-linux-amd64.tar.gz veps-web.tar.gz >SHA256SUMS

.PHONY: formal lean-proof
lean-proof:
	cd formal && lake build && lake env lean Axioms.lean

formal: lean-proof
	mkdir -p build
	VEPS_EXTRACT="$(CURDIR)/build/gnark.rows" $(GO) test -count=1 -run '^TestExtract$$' -v ./cmd/prove
	formal/.lake/build/bin/audit assets/model.bin build/gnark.rows

.PHONY: lean-recheck
lean-recheck: lean-proof
	cd formal && (ulimit -s 65536 && lake env leanchecker --fresh --verbose VePS)
