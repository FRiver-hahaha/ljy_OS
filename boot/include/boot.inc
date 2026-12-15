; ==========================================
; boot.inc 配置文件
; ==========================================

; 引导器 (Loader) 信息
LOADER_BASE_ADDR equ 0x900
LOADER_START_SECTOR equ 0x2

; ---------------- 分页相关 ----------------
; 定义页目录表物理地址：1MB 处 (0x100000)
PAGE_DIR_TABLE_POS  equ 0x100000

; 页目录项 / 页表项属性
PG_P    equ 1b      ; Present 位：1 表示在内存中
PG_RW_R equ 00b     ; Read/Write 位：00 表示只读
PG_RW_W equ 10b     ; Read/Write 位：10 表示可读写
PG_US_S equ 000b    ; User/Supervisor 位：特权级 0/1/2 可访问(系统级)
PG_US_U equ 100b    ; User/Supervisor 位：所有特权级可访问(用户级)

; ---------------- 内核信息 ----------------
KERNEL_START_SECTOR  equ 0x9           ; kernel.bin 所在扇区号
KERNEL_BIN_BASE_ADDR equ 0x70000       ; kernel.bin 加载到内存的临时物理地址
KERNEL_ENTRY_POINT   equ 0xc0001500    ; 内核入口虚拟地址 (链接时 -Ttext 0xc0001500)

; ELF 程序头类型
PT_NULL equ 0

; ---------------- 段描述符属性 ----------------
; 每个常量只占自己那几位，靠加法拼成高 4 字节
; 位置：G=23, D=22, L=21, AVL=20, LIMIT2=19~16, P=15, DPL=14~13, S=12, TYPE=11~8

; 4 字节粒度 (4KB)，位 23
DESC_G_4K   equ 1 << 23

; 默认操作数大小 (32位)，位 22
DESC_D_32   equ 1 << 22

; 64位代码段标志 (设为0)，位 21
DESC_L      equ 0

; 保留位 (设为0)，位 20
DESC_AVL    equ 0

; 段界限的高 4 位，位 19~16
DESC_LIMIT_CODE2  equ 0xF << 16
DESC_LIMIT_DATA2  equ DESC_LIMIT_CODE2
DESC_LIMIT_VIDEO2 equ 0

; 段存在位 P (1 表示在内存中)，位 15
DESC_P      equ 1 << 15

; 特权级 DPL (00 表示 0 特权级，即内核级)，位 14~13
DESC_DPL_0  equ 0 << 13
DESC_DPL_1  equ 1 << 13
DESC_DPL_2  equ 2 << 13
DESC_DPL_3  equ 3 << 13

; 描述符类型 S (1 表示代码段或数据段，0 表示系统段)，位 12
DESC_S_CODE equ 1 << 12
DESC_S_DATA equ DESC_S_CODE
DESC_S_sys  equ 0

; 段类型 TYPE，位 11~8
; 代码段：可执行、非一致性、不可读 (1000)
DESC_TYPE_CODE equ 0x8 << 8
; 数据段：可读、向上扩展、可写 (0010)
DESC_TYPE_DATA equ 0x2 << 8

; ---------------- 组合描述符 ----------------
; 代码段高 4 字节：P=1, DPL=0, S=1, TYPE=1000, 4K粒度, 32位
DESC_CODE_HIGH4 equ DESC_G_4K + DESC_D_32 + DESC_L + DESC_AVL + DESC_LIMIT_CODE2 + DESC_P + DESC_DPL_0 + DESC_S_CODE + DESC_TYPE_CODE

; 数据段高 4 字节
DESC_DATA_HIGH4 equ DESC_G_4K + DESC_D_32 + DESC_L + DESC_AVL + DESC_LIMIT_DATA2 + DESC_P + DESC_DPL_0 + DESC_S_DATA + DESC_TYPE_DATA

; 显存段高 4 字节：基址 0xB8000 的 23~16 位是 0x0B，放在高 4 字节的最低位
DESC_VIDEO_HIGH4 equ 0x0B + DESC_G_4K + DESC_D_32 + DESC_L + DESC_AVL + DESC_LIMIT_VIDEO2 + DESC_P + DESC_DPL_0 + DESC_S_DATA + DESC_TYPE_DATA

; ---------------- 选择子属性 ----------------
; RPL (请求特权级)
RPL0 equ 00b
RPL1 equ 01b
RPL2 equ 10b
RPL3 equ 11b
; TI (选择子来源，0 为 GDT，1 为 LDT)
TI_GDT equ 000b
TI_LDT equ 100b
