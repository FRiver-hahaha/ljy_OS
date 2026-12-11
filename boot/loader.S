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

; 预留描述符空位。顶上的 jmp 占 3 字节、4 个描述符占 32 字节，
; 这里补 477 字节，正好把 total_mem_bytes 顶到文件偏移 0x200 处
times 477 db 0

; total_mem_bytes 用于保存内存容量，以字节为单位，此位置比较好记
; 当前偏移 loader.bin 文件头 0x200 字节
; loader.bin 的加载地址是 0x900
; 故 total_mem_bytes 内存中的地址是 0xb00
; 将来在内核中咱们会引用此地址
total_mem_bytes dd 0

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; 以下是定义 gdt 的指针，前 2 字节是 gdt 界限，后 4 字节是 gdt 起始地址
gdt_ptr dw GDT_LIMIT
        dd GDT_BASE

; 人工对齐: total_mem_bytes4 + gdt_ptr6 + ards_buf244 + ards_nr2, 共 256 字节
ards_buf times 244 db 0
ards_nr dw 0                   ; 用于记录 ARDS 结构体数量

; 选择子计算
; 索引左移3位，加上 TI (0) 和 RPL (0)
SELECTOR_CODE  equ (0x0001 << 3) + TI_GDT + RPL0
SELECTOR_DATA  equ (0x0002 << 3) + TI_GDT + RPL0
SELECTOR_VIDEO equ (0x0003 << 3) + TI_GDT + RPL0

loader_start:
    ; 关中断：进保护模式时还没有建立 IDT，这时来一个时钟中断就会
    ; 走不存在的门，直接三重异常复位。等中断描述符表建好了再开。
    cli

    ; ds/es/ss 都归 0，ards_buf 的物理地址才不会偏
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, LOADER_STACK_TOP

    ; ------------------------------------------
    ; 在实模式下使用 BIOS int 0x10 打印字符串
    ; ------------------------------------------
    mov bp, loadermsg       ; ES:BP = 字符串地址
    mov cx, 17              ; CX = 字符串长度
    mov ax, 0x1301          ; AH = 13(打印), AL = 01(光标跟随)
    mov bx, 0x001f          ; 页号为0(BH=0) 蓝底粉红字(BL=1fh)
    mov dx, 0x1800          ; 坐标: 行号18(0x18), 列号0(0x00)
    int 0x10                ; 10h 号中断

;==================================================================================================
; 2. 获取内存大小（三种方法）
;--------------------------------------------------------------------------------------------------
; 方法1：BIOS 中断 0x15 子功能 0xE820 (获取内存布局)
;==================================================================================================
; int 15h eax = 0000E820h, edx = 534D4150h ('SMAP') 获取内存布局
   xor ebx, ebx                ; 第一次调用时，ebx 值要为 0
   mov edx, 0x534d4150         ; edx 只赋值一次，循环体中不会改变
   mov di, ards_buf            ; ards 结构缓冲区
.e820_mem_get_loop:            ; 循环获取每个 ARDS 内存范围描述结构
   mov eax, 0x0000e820         ; 执行 int 0x15 后，eax 值变为 0x534d4150，
                               ; 所以每次执行 int 前都要更新为子功能号
   mov ecx, 20                 ; ARDS 地址范围描述符结构大小是 20 字节
   int 0x15
   jc .e820_failed_so_try_e801 ; 若 cf 位为 1 则有错误发生，尝试 0xe801 子功能
   add di, cx                  ; 使 di 增加 20 字节指向缓冲区中新的 ARDS 结构位置
   inc word [ards_nr]          ; 记录 ARDS 数量
   cmp ebx, 0                  ; 若 ebx 为 0 且 cf 不为 1，这说明 ards 全部返回
   jnz .e820_mem_get_loop      ; 当前已是最后一个

; 在所有 ards 结构中，
; 找出 (base_add_low + length_low) 的最大值，即内存的容量
   mov cx, [ards_nr]           ; 遍历每一个 ARDS 结构体，循环次数是 ARDS 的数量
   mov ebx, ards_buf
   xor edx, edx                ; edx 为最大的内存容量，在此先清 0
.find_max_mem_area:
; 无需判断 type 是否为 1，最大的内存块一定是可被使用的
   mov eax, [ebx]              ; base_add_low
   add eax, [ebx+8]            ; length_low
   add ebx, 20                 ; 指向缓冲区中下一个 ARDS 结构
   cmp edx, eax
   jge .next_ards
   mov edx, eax                ; edx 为总内存大小
.next_ards:
   loop .find_max_mem_area
   jmp .mem_get_ok

;==================================================================================================
; 方法2：BIOS 中断 0x15 子功能 0xE801 (获取内存大小，最大支持 4G)
;==================================================================================================
.e820_failed_so_try_e801:
; int 15h ax = E801h 获取内存大小，最大支持 4G
; 返回后，ax cx 值一样，以 KB 为单位，bx dx 值一样，以 64KB 为单位
; 在 ax 和 cx 寄存器中为低 16MB，在 bx 和 dx 寄存器中为 16MB 到 4GB
   mov ax, 0xe801
   int 0x15
   jc .e801_failed_so_try88    ; 若当前 e801 方法失败，就尝试 0x88 方法

; 1 先算出低 15MB 的内存
; ax 和 cx 中是以 KB 为单位的内存数量，将其转换为以 byte 为单位
   mov cx, 0x400               ; cx 和 ax 值一样，cx 用作乘数
   mul cx
   shl edx, 16
   and eax, 0x0000FFFF
   or edx, eax
   add edx, 0x100000           ; ax 只是 15MB，故要加 1MB
   mov esi, edx                ; 先把低 15MB 的内存容量存入 esi 寄存器备份

; 2 再将 16MB 以上的内存转换为 byte 为单位
; 寄存器 bx 和 dx 中是以 64KB 为单位的内存数量
   xor eax, eax
   mov ax, bx
   mov ecx, 0x10000            ; 0x10000 十进制为 64KB
   mul ecx                     ; 32 位乘法，默认的被乘数是 eax，积为 64 位
                               ; 高 32 位存入 edx，低 32 位存入 eax
   add esi, eax
; 由于此方法只能测出 4GB 以内的内存，故 32 位 eax 足够了
; edx 肯定为 0，只加 eax 便可
   mov edx, esi                ; edx 为总内存大小
   jmp .mem_get_ok

;==================================================================================================
; 方法3：BIOS 中断 0x15 子功能 0x88 (获取内存大小，只能获取 64MB 之内)
;==================================================================================================
.e801_failed_so_try88:
; int 15 后，ax 存入的是以 KB 为单位的内存容量
   mov ah, 0x88
   int 0x15
   jc .error_hlt               ; 若仍然出错，则死循环
   and eax, 0x0000FFFF

; 16 位乘法，被乘数是 ax，积为 32 位。积的高 16 位在 dx 中
; 积的低 16 位在 ax 中
   mov cx, 0x400               ; 0x400 等于 1024，将 ax 中的内存容量换为以 byte 为单位
   mul cx
   shl edx, 16
   or edx, eax                 ; 把 dx 移到高 16 位
                               ; 把积的低 16 位组合到 edx，为 32 位的积
   add edx, 0x100000           ; 0x88 子功能只会返回 1MB 以上的内存
                               ; 故实际内存大小要加上 1MB

;==================================================================================================
; 保存结果
;==================================================================================================
.mem_get_ok:
   mov [total_mem_bytes], edx  ; 将内存大小保存到 total_mem_bytes 变量中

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

; 三种方法都失败时的死循环
.error_hlt:
    jmp $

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

    ; 第 1 行行首（每行 80 字符，每个字符 2 字节）
    mov esi, 160
    mov ecx, memmsg_len
    mov edi, memmsg
.print_msg:
    mov al, [edi]
    mov ah, 0x4f                 ; 红底白字
    mov [gs:esi], ax
    inc edi
    add esi, 2
    loop .print_msg

    ; 把 total_mem_bytes 以 8 位十六进制打出来
    mov eax, [total_mem_bytes]
    mov ecx, 8
.print_hex:
    rol eax, 4                   ; 把最高 4 位转到最低 4 位
    mov edx, eax
    and edx, 0x0f
    cmp dl, 9
    jbe .digit
    add dl, 7                    ; 10~15 变成 'A'~'F'
.digit:
    add dl, '0'
    mov dh, 0x4f
    mov [gs:esi], dx
    add esi, 2
    loop .print_hex

    jmp $

loadermsg db '2 loader in real.' ; 注意：原书这里放在了最后，大小写和标点不要错
memmsg db 'total mem = 0x'
memmsg_len equ $ - memmsg