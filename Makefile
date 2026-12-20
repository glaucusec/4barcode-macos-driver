CC := xcrun clang
MACOSX_DEPLOYMENT_TARGET ?= 11.0
CFLAGS := -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror -mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET)
CPPFLAGS :=
LDLIBS := -lcups
BUILD_DIR := build
TARGET := $(BUILD_DIR)/rasterto4barcode-tspl

.PHONY: all clean test sanitize install uninstall add-test-queue check-arch

all: $(TARGET)

$(TARGET): src/rasterto4barcode_tspl.c | $(BUILD_DIR)
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -o $@ $(LDLIBS)

$(BUILD_DIR):
	mkdir -p $@

check-arch: $(TARGET)
	@file $(TARGET)
	@file $(TARGET) | grep -q 'arm64'

test: $(TARGET)
	$(CC) $(CPPFLAGS) $(CFLAGS) tests/make_test_raster.c -o $(BUILD_DIR)/make_test_raster $(LDLIBS)
	$(CC) $(CPPFLAGS) $(CFLAGS) tests/make_gray_raster.c -o $(BUILD_DIR)/make_gray_raster $(LDLIBS)
	python3 tests/test_filter.py
	cupstestppd -I filters -q resources/4B-2054N-open.ppd

sanitize: | $(BUILD_DIR)
	$(CC) $(CPPFLAGS) -std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror \
		-mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET) -fsanitize=address,undefined \
		src/rasterto4barcode_tspl.c -o $(BUILD_DIR)/rasterto4barcode-tspl-sanitize $(LDLIBS)

install: $(TARGET)
	sudo ./scripts/install.sh

uninstall:
	sudo ./scripts/uninstall.sh

add-test-queue:
	sudo ./scripts/add-test-queue.sh

clean:
	rm -rf $(BUILD_DIR)
