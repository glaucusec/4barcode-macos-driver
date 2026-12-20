CC := xcrun clang
MACOSX_DEPLOYMENT_TARGET ?= 11.0
CFLAGS := -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror -mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET)
CPPFLAGS :=
LDLIBS := -lcups
BUILD_DIR := build
TARGET := $(BUILD_DIR)/rasterto4barcode-tspl
SWIFTC := xcrun swiftc
UTILITY_MIN_MACOS := 13.0
UTILITY_CORE := $(wildcard utility/Sources/Core/*.swift)
UTILITY_SOURCES := $(UTILITY_CORE) $(wildcard utility/Sources/App/*.swift)
UTILITY_APP := $(BUILD_DIR)/4BarcodeUtility.app
UTILITY_BIN := $(UTILITY_APP)/Contents/MacOS/4BarcodeUtility

.PHONY: all clean test test-utility utility sanitize install uninstall add-test-queue check-arch

all: $(TARGET) utility

$(TARGET): src/rasterto4barcode_tspl.c | $(BUILD_DIR)
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -o $@ $(LDLIBS)

$(BUILD_DIR):
	mkdir -p $@

utility: $(UTILITY_BIN)

$(UTILITY_BIN): $(UTILITY_SOURCES) utility/Info.plist | $(BUILD_DIR)
	mkdir -p $(UTILITY_APP)/Contents/MacOS
	cp utility/Info.plist $(UTILITY_APP)/Contents/Info.plist
	$(SWIFTC) -O -parse-as-library -target arm64-apple-macos$(UTILITY_MIN_MACOS) \
		$(UTILITY_SOURCES) -o $@
	codesign --force --sign - $(UTILITY_APP)

test-utility: | $(BUILD_DIR)
	$(SWIFTC) -target arm64-apple-macos$(UTILITY_MIN_MACOS) \
		$(UTILITY_CORE) utility/Tests/main.swift -o $(BUILD_DIR)/utility-tests
	$(BUILD_DIR)/utility-tests resources/4B-2054N-open.ppd

check-arch: $(TARGET)
	@file $(TARGET)
	@file $(TARGET) | grep -q 'arm64'

test: $(TARGET) test-utility
	$(CC) $(CPPFLAGS) $(CFLAGS) tests/make_test_raster.c -o $(BUILD_DIR)/make_test_raster $(LDLIBS)
	$(CC) $(CPPFLAGS) $(CFLAGS) tests/make_gray_raster.c -o $(BUILD_DIR)/make_gray_raster $(LDLIBS)
	python3 tests/test_filter.py
	cupstestppd -I filters -q resources/4B-2054N-open.ppd

sanitize: | $(BUILD_DIR)
	$(CC) $(CPPFLAGS) -std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror \
		-mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET) -fsanitize=address,undefined \
		src/rasterto4barcode_tspl.c -o $(BUILD_DIR)/rasterto4barcode-tspl-sanitize $(LDLIBS)

install: $(TARGET) utility
	sudo ./scripts/install.sh

uninstall:
	sudo ./scripts/uninstall.sh

add-test-queue:
	sudo ./scripts/add-test-queue.sh

clean:
	rm -rf $(BUILD_DIR)
