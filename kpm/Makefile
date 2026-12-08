NDK_BIN ?= $(if $(ANDROID_NDK_HOME),$(ANDROID_NDK_HOME)/toolchains/llvm/prebuilt/linux-x86_64/bin,$(shell ls -d $(HOME)/Android/Sdk/ndk/*/toolchains/llvm/prebuilt/linux-x86_64/bin 2>/dev/null | sort -V | tail -n 1))
CC      := $(NDK_BIN)/aarch64-linux-android34-clang
LD      := $(NDK_BIN)/ld.lld
KP_DIR  ?= $(HOME)/Public/kpm/KernelPatch

INC_DIRS := . include patch/include linux/include linux/arch/arm64/include linux/tools/arch/arm64/include
INC_FLAGS := $(foreach d,$(INC_DIRS),-I$(KP_DIR)/kernel/$(d))

KPM_CFLAGS := -nostdinc -ffreestanding -fno-builtin -O2 \
              -mgeneral-regs-only -ffixed-x18 \
              -Wall -Wextra -mno-outline-atomics \
              -fno-pic -fno-PIC -fno-pie -fno-stack-protector \
              -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-exceptions

KPM_OBJS := kpm_core.o kpm_fs.o kpm_antidebug.o kpm_syscall.o kpm_mem.o kpm_hwbp.o kpm_ctrl.o

all: splyra_bridge.kpm poc_client

%.o: %.c splyra_bridge.h
	$(CC) $(KPM_CFLAGS) $(INC_FLAGS) -c $< -o $@

splyra_bridge.kpm: $(KPM_OBJS) kpm.lds
	$(LD) -r -T kpm.lds -o $@ $(KPM_OBJS)

poc_client: poc_client.c
	$(CC) -O2 -Wall -Wextra -pie $< -o $@

clean:
	rm -f $(KPM_OBJS) splyra_bridge.o splyra_bridge.kpm poc_client

.PHONY: all clean
