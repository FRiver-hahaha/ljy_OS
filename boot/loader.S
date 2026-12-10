%include "boot.inc"

section loader vstart=LOADER_BASE_ADDR
LOADER_STACK_TOP equ LOADER_BASE_ADDR ; 设置栈顶指针
jmp loader_start                      ; 跳转到程序入口

; ==========================================
; 1. 构建 GDT 及其内部描述符
; ==========================================
GDT_BASE: 
    dd 0x00000000   ; 第 0 个描述符必须是空的
    dd 0x00000000

CODE_DESC: 
    dd 0x0000FFFF   ; 代码段界限低16位 + 基址低16位 (基址为0)
    dd DESC_CODE_HIGH4 ; 高32位属性 (包含了高4位界限, 基址高8位等)

DATA_STACK_DESC:
    dd 0x0000FFFF
    dd DESC_DATA_HIGH4

VIDEO_DESC:         ; 显存段
    dd 0x80000007   ; 界限为 0x07, 基址低16位为 0x8000 (因为基址是 0xB8000，低16位为0x8000)
    dd DESC_VIDEO_HIGH4 ; 高32位属性 (包含了基址高8位等，即 0x0B)

GDT_SIZE equ $ - GDT_BASE
GDT_LIMIT equ GDT_SIZE - 1

times 60 dq 0       ; 预留 60 个描述符的空位 (8字节 * 60)

; 选择子计算
; 索引左移3位，加上 TI (0) 和 RPL (0)
SELECTOR_CODE  equ (0x0001 << 3) + TI_GDT + RPL0
SELECTOR_DATA  equ (0x0002 << 3) + TI_GDT + RPL0
SELECTOR_VIDEO equ (0x0003 << 3) + TI_GDT + RPL0

; ==========================================
; 2. 定义 GDTR 指针
; ==========================================
gdt_ptr:
    dw GDT_LIMIT    ; 2 字节的 GDT 界限
    dd GDT_BASE     ; 4 字节的 GDT 起始地址

loader_start:
    ; 关中断：进保护模式时还没有建立 IDT，这时来一个时钟中断就会
    ; 走不存在的门，直接三重异常复位。等中断描述符表建好了再开。
    cli

    ; ------------------------------------------
    ; 在实模式下使用 BIOS int 0x10 打印字符串
    ; ------------------------------------------
    mov sp, LOADER_BASE_ADDR
    mov bp, loadermsg       ; ES:BP = 字符串地址
    mov cx, 17              ; CX = 字符串长度
    mov ax, 0x1301          ; AH = 13(打印), AL = 01(光标跟随)
    mov bx, 0x001f          ; 页号为0(BH=0) 蓝底粉红字(BL=1fh)
    mov dx, 0x1800          ; 坐标: 行号18(0x18), 列号0(0x00)
    int 0x10                ; 10h 号中断

; ==========================================
; 3. 准备进入保护模式
; ==========================================
    ; 1: 打开 A20 地址线
    in al, 0x92
    or al, 0000_0010B
    out 0x92, al

    ; 2: 加载 GDT
    lgdt [gdt_ptr]

    ; 3: 将 cr0 的 PE 位置 1
    mov eax, cr0
    or eax, 0x00000001
    mov cr0, eax

    ; 4: 刷新流水线并跳转
    jmp dword SELECTOR_CODE:p_mode_start

; ==========================================
; 4. 32 位保护模式下的代码
; ==========================================
[bits 32]
p_mode_start:
    ; 初始化段寄存器
    mov ax, SELECTOR_DATA
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, LOADER_STACK_TOP

    ; 初始化显存段寄存器 gs
    mov ax, SELECTOR_VIDEO
    mov gs, ax

    ; 在屏幕第二行开头（偏移 160 字节，即 160 = 80*2）打印字符 'P'
    mov byte [gs:160], 'P'

    jmp $

loadermsg db '2 loader in real.' ; 注意：原书这里放在了最后，大小写和标点不要错