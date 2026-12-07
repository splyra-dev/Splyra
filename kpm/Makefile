NDK_BIN ?= $(if $(ANDROID_NDK_HOME),$(ANDROID_NDK_HOME)/toolchains/llvm/prebuilt/linux-x86_64/bin,$(shell ls -d $(HOME)/Android/Sdk/ndk/*/toolchains/llvm/prebuilt/linux-x86_64/bin 2>/dev/null | sort -V | tail -n 1))
CC      := $(NDK_BIN)/aarch64-linux-android34-clang
LD      := $(NDK_BIN)/ld.lld

KP_DIR  ?= $(HOME)/Public/kpm/KernelPatch

KPM_CFLAGS := -nostdinc -ffreestanding -O2 \
              -Wall -Wextra -mno-outline-atomics \
              -fno-pic -fno-PIC -fno-pie -fno-stack-protector \
              -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-exceptions

INC_DIRS  := . include patch/include linux/include linux/arch/arm64/include linux/tools/arch/arm64/include
INC_FLAGS := $(foreach d,$(INC_DIRS),-I$(KP_DIR)/kernel/$(d))

all: splyra_bridge.kpm poc_client

splyra_bridge.o: splyra_bridge.c
	$(CC) $(KPM_CFLAGS) $(INC_FLAGS) -c $< -o $@

splyra_bridge.kpm: splyra_bridge.o kpm.lds
	$(LD) -r -T kpm.lds -o $@ $<

poc_client: poc_client.c
	$(CC) -O2 -Wall -Wextra $< -o $@

clean:
	rm -f *.o *.kpm poc_client

.PHONY: all clean
