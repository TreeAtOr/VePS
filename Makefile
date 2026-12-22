GO ?= go
PYTHON ?= python3
TINYGO ?= tinygo
TINYFLAGS = -target=wasm -buildmode=c-shared -tags=purego -no-debug -opt=2
OUT ?= build/demo
TRAIN_DIR ?= build/training

.PHONY: all test prove wasm browser-test train training-test trained-demo
all:
	mkdir -p build
	$(GO) build -trimpath -buildvcs=false -o build/ ./cmd/witness ./cmd/prove ./cmd/verify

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
	$(PYTHON) -m training.export $(TRAIN_DIR)/model.bin
	mkdir -p $(TRAIN_DIR)/bin
	$(GO) build -trimpath -buildvcs=false -ldflags "-X veps.modelSHA256=$$(sha256sum $(TRAIN_DIR)/model.bin | cut -d' ' -f1)" -o $(TRAIN_DIR)/bin/ ./cmd/prove ./cmd/verify ./cmd/witness
	$(TRAIN_DIR)/bin/prove $(TRAIN_DIR)/model.bin $(TRAIN_DIR)/proofs testdata/0/input.chw
	$(TRAIN_DIR)/bin/verify $(TRAIN_DIR)/proofs/vk.bin $(TRAIN_DIR)/proofs/0 $(TRAIN_DIR)/proofs/0/hash.bin

wasm:
	mkdir -p build
	$(TINYGO) build $(TINYFLAGS) -o build/witness.wasm ./cmd/wasmwitness
	sh tools/build-verify.sh $(TINYGO) build $(TINYFLAGS) -o build/verify.wasm ./cmd/wasmverify
	cp "$$($(TINYGO) env TINYGOROOT)/targets/wasm_exec.js" build/
	gzip -n -6 -c assets/model.bin >build/model.bin.gz

browser-test: wasm
	node web/test.mjs
