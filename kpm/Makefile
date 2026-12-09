PYTHON ?= $(shell command -v python3 2>/dev/null || command -v python 2>/dev/null || echo python3)

BUILD_ARGS := \
	$(if $(KP_DIR),--kp-dir "$(KP_DIR)") \
	$(if $(NDK_BIN),--ndk-bin "$(NDK_BIN)") \
	$(if $(ANDROID_NDK_HOME),--ndk "$(ANDROID_NDK_HOME)") \
	$(if $(API_LEVEL),--api "$(API_LEVEL)")

all:
	@$(PYTHON) build.py $(BUILD_ARGS) all

kpm:
	@$(PYTHON) build.py $(BUILD_ARGS) kpm

splyra_bridge.kpm:
	@$(PYTHON) build.py $(BUILD_ARGS) splyra_bridge.kpm

poc_client:
	@$(PYTHON) build.py $(BUILD_ARGS) poc_client

check:
	@$(PYTHON) build.py $(BUILD_ARGS) check

fetch-kp:
	@$(PYTHON) build.py $(BUILD_ARGS) fetch-kp

clean:
	@$(PYTHON) build.py clean

clean-cache:
	@$(PYTHON) build.py clean-cache

.PHONY: all kpm splyra_bridge.kpm poc_client check fetch-kp clean clean-cache
