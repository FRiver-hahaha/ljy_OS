# ---------------------------------------------------------------
# 汇编 boot/mbr.S、boot/loader.S，编译 kernel/main.c，并把它们写进 hd60M.img
#
#   make         汇编 + 写盘（.bin 没了会自动重新生成）
#   make clean   删掉 boot 下的 .bin 和 kernel 下的 .o/.bin，镜像里的内容不受影响
#   make run     启动 bochs
#   make dbg     带调试器启动
#   make unlock  清掉上次残留的镜像锁
# ---------------------------------------------------------------

# 优先用随包的 bin/nasm；哪天删了它，就退回 PATH 里的 nasm
ifeq ($(wildcard bin/nasm),)
  NASM := $(shell command -v nasm 2>/dev/null || echo nasm)
else
  NASM := bin/nasm
endif

BOCHS := bin/bochs
INC   := boot/include
IMG   := hd60M.img

# 和 bochsrc.disk 里的几何参数对齐：121 柱面 × 16 磁头 × 63 扇区
CYL  := 121
HEAD := 16
SPT  := 63

MBR_BIN    := boot/mbr.bin
LOADER_BIN := boot/loader.bin
# 要和 boot.inc 里的 LOADER_BASE_SECTOR 对上
LOADER_SEC := 2

CC         := gcc
LD         := ld
KERNEL_CFLAGS := -m32 -ffreestanding -fno-pic -fno-stack-protector -fno-builtin -fcf-protection=none -I thread -I kernel -I device -I lib -I lib/kernel
KERNEL_DEPS   := thread/thread.h thread/sync.h kernel/global.h kernel/interrupt.h kernel/init.h kernel/debug.h kernel/memory.h device/timer.h device/console.h device/keyboard.h device/ioqueue.h lib/kernel/print.h lib/kernel/io.h lib/kernel/bitmap.h lib/kernel/list.h lib/string.h lib/stdint.h
KERNEL_OBJS   := kernel/main.o kernel/interrupt.o kernel/init.o kernel/kernel.o kernel/debug.o kernel/memory.o device/timer.o
PRINT_OBJ  := lib/kernel/print.o
STRING_OBJ := lib/string.o
BITMAP_OBJ := lib/kernel/bitmap.o
THREAD_OBJ := thread/thread.o
SWITCH_OBJ := thread/switch.o
SYNC_OBJ   := thread/sync.o
CONSOLE_OBJ := device/console.o
KEYBOARD_OBJ := device/keyboard.o
IOQUEUE_OBJ := device/ioqueue.o
LIST_OBJ   := lib/kernel/list.o
KERNEL_BIN := kernel/kernel.bin
# 要和 boot.inc 里的 KERNEL_START_SECTOR 对上
KERNEL_SEC := 9

.PHONY: all clean run dbg unlock check-nasm

all: check-nasm $(IMG)

check-nasm:
	@command -v $(NASM) >/dev/null 2>&1 || { \
	  echo "找不到 nasm：bin/nasm 不在了，PATH 里也没有"; exit 1; }

$(MBR_BIN): boot/mbr.S $(INC)/boot.inc
	$(NASM) -I $(INC)/ -o $@ $<

$(LOADER_BIN): boot/loader.S $(INC)/boot.inc
	$(NASM) -I $(INC)/ -o $@ $<

kernel/%.o: kernel/%.c $(KERNEL_DEPS)
	$(CC) $(KERNEL_CFLAGS) -c -o $@ $<

device/%.o: device/%.c $(KERNEL_DEPS)
	$(CC) $(KERNEL_CFLAGS) -c -o $@ $<

thread/%.o: thread/%.c $(KERNEL_DEPS)
	$(CC) $(KERNEL_CFLAGS) -c -o $@ $<

thread/switch.o: thread/switch.S
	$(NASM) -f elf -o $@ $<

kernel/kernel.o: kernel/kernel.S
	$(NASM) -f elf -o $@ $<

$(PRINT_OBJ): lib/kernel/print.S
	$(NASM) -f elf -o $@ $<

lib/%.o: lib/%.c $(KERNEL_DEPS)
	$(CC) $(KERNEL_CFLAGS) -c -o $@ $<

$(KERNEL_BIN): $(KERNEL_OBJS) $(PRINT_OBJ) $(STRING_OBJ) $(BITMAP_OBJ) $(LIST_OBJ) $(THREAD_OBJ) $(SWITCH_OBJ) $(SYNC_OBJ) $(CONSOLE_OBJ) $(KEYBOARD_OBJ) $(IOQUEUE_OBJ)
	$(LD) -m elf_i386 -Ttext 0xc0001500 -e main -o $@ $(KERNEL_OBJS) $(PRINT_OBJ) $(STRING_OBJ) $(BITMAP_OBJ) $(LIST_OBJ) $(THREAD_OBJ) $(SWITCH_OBJ) $(SYNC_OBJ) $(CONSOLE_OBJ) $(KEYBOARD_OBJ) $(IOQUEUE_OBJ)

$(IMG): $(MBR_BIN) $(LOADER_BIN) $(KERNEL_BIN)
	@if [ ! -f $@ ]; then \
	  echo "镜像不存在，先建一个空的 $@"; \
	  truncate -s $$(( $(CYL) * $(HEAD) * $(SPT) * 512 )) $@; \
	fi
	dd if=$(MBR_BIN)    of=$@ bs=512 seek=0 conv=notrunc status=none
	dd if=$(LOADER_BIN) of=$@ bs=512 seek=$(LOADER_SEC) conv=notrunc status=none
	dd if=$(KERNEL_BIN) of=$@ bs=512 seek=$(KERNEL_SEC) conv=notrunc status=none
	@echo "已写入：$(MBR_BIN) -> 第 0 扇区，$(LOADER_BIN) -> 第 $(LOADER_SEC) 扇区，$(KERNEL_BIN) -> 第 $(KERNEL_SEC) 扇区"

run:
	$(BOCHS) -f bochsrc.disk -q

dbg:
	$(BOCHS) -f bochsrc.disk -q -debugger

unlock:
	rm -f $(IMG).lock
	@echo "镜像锁已清掉"

clean:
	rm -f $(MBR_BIN) $(LOADER_BIN) $(KERNEL_BIN) $(KERNEL_OBJS) $(PRINT_OBJ) $(STRING_OBJ) $(BITMAP_OBJ) $(LIST_OBJ) $(THREAD_OBJ) $(SWITCH_OBJ) $(SYNC_OBJ) $(CONSOLE_OBJ) $(KEYBOARD_OBJ) $(IOQUEUE_OBJ)
	@echo "已删掉 .bin/.o，make 会重新生成"
