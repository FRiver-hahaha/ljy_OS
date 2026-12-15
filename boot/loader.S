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

    ; 先把 kernel.bin 读进 0x70000 的临时区（此时还没开分页，直接按物理地址写）
    mov eax, KERNEL_START_SECTOR
    mov ebx, KERNEL_BIN_BASE_ADDR
    mov ecx, 200                 ; 200 * 512 = 100KB，够放现在这个小内核
    call rd_disk_m_32

    ; 创建页目录和页表
    call setup_page

    ; ------------------------------------------
    ; 开启分页
    ; ------------------------------------------
    ; 先把当前 GDTR 的内容存回 gdt_ptr，下面要改 GDT 的基址和显存段描述符
    sgdt [gdt_ptr]

    ; 显存段是第 3 个描述符，高 4 字节里第 24~31 位是段基址的高 8 位
    ; 或上 0xC0000000 之后，显存段基址从 0xB8000 变成 0xC00B8000
    mov ebx, [gdt_ptr + 2]
    or dword [ebx + 0x18 + 4], 0xc0000000

    ; GDT 本身的基址也加上 0xC0000000，搬到内核的高地址
    add dword [gdt_ptr + 2], 0xc0000000

    ; 栈指针同样挪到高地址
    add esp, 0xc0000000

    ; 把页目录的物理地址交给 cr3
    mov eax, PAGE_DIR_TABLE_POS
    mov cr3, eax

    ; 打开 cr0 的 PG 位（第 31 位）
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax

    ; 页已经开了，用新的 GDT 基址重新加载
    lgdt [gdt_ptr]

    ; 重新加载 gs：不重新 mov gs 的话，寄存器里缓存的还是旧的 0xB8000
    mov ax, SELECTOR_VIDEO
    mov gs, ax

    ; 用远跳转重新加载 CS（GDT 已经换了基址），顺带刷新流水线
    jmp SELECTOR_CODE:enter_kernel

enter_kernel:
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

    ; 分页已经开了，往第 2 行写个 V 证明显存还能访问
    mov byte [gs:320], 'V'
    mov byte [gs:321], 0x4f

    ; 把 kernel.bin 里的各个段拷到链接地址（这时栈还是 loader 的）
    call kernel_init

    ; 切到内核栈：0xc009f000 是书里的内核栈顶，映射到物理 0x9f000
    mov esp, 0xc009f000

    ; 跳到内核入口
    jmp KERNEL_ENTRY_POINT

; ==========================================
; 读磁盘：eax=起始扇区，ebx=目标地址，ecx=扇区数
; ==========================================
rd_disk_m_32:
    mov esi, eax                ; 备份 eax
    mov di, cx                  ; 备份扇区数

    mov dx, 0x1f2
    mov al, cl
    out dx, al                  ; 第 1 步：要读的扇区数

    mov eax, esi                ; 恢复 eax

    mov dx, 0x1f3
    out dx, al                  ; 第 2 步：LBA 低 8 位
    mov cl, 8
    shr eax, cl
    mov dx, 0x1f4
    out dx, al                  ; LBA 中 8 位
    shr eax, cl
    mov dx, 0x1f5
    out dx, al                  ; LBA 高 8 位
    shr eax, cl
    and al, 0x0f
    or al, 0xe0                 ; 第 3 步：LBA 模式 + 主盘
    mov dx, 0x1f6
    out dx, al

    mov dx, 0x1f7
    mov al, 0x20
    out dx, al                  ; 第 4 步：发读命令

.not_ready:
    nop
    in al, dx                   ; 读状态
    and al, 0x88
    cmp al, 0x08
    jnz .not_ready              ; 等 DRQ

    ; 第 5 步：从 0x1f0 读数据
    mov ax, di
    mov dx, 256
    mul dx
    mov cx, ax
    mov dx, 0x1f0

.go_on_read:
    in ax, dx
    mov [ebx], ax
    add ebx, 2
    loop .go_on_read
    ret

; ==========================================
; 5. 创建页目录及页表
; ==========================================
setup_page:
    ; 先把页目录占用的空间逐字节清 0 (4KB = 4096 字节)
    mov ecx, 4096
    mov esi, 0
.clear_page_dir:
    mov byte [PAGE_DIR_TABLE_POS + esi], 0
    inc esi
    loop .clear_page_dir

    ; 开始创建页目录项 (PDE)
    mov eax, PAGE_DIR_TABLE_POS
    add eax, 0x1000             ; 此时 eax 为第一个页表的位置 (0x101000)
    mov ebx, eax                ; 此处为 ebx 赋值，是为 .create_pte 做准备

    ; 将页目录项 0 和 0xc00 都存为第一个页表的地址
    ; 这样 0x00000000~0x000FFFFF 和 0xC0000000~0xC00FFFFF 指向同一物理内存
    or eax, PG_US_U | PG_RW_W | PG_P
    mov [PAGE_DIR_TABLE_POS + 0x0], eax    ; 第 1 个目录项 (0x00000000)
    mov [PAGE_DIR_TABLE_POS + 0xc00], eax  ; 索引 768 (0xc0000000)，0xc00/4=768

    ; 使最后一个目录项指向页目录表自己的地址 (自映射)
    sub eax, 0x1000                        ; eax 恢复为 0x100000
    mov [PAGE_DIR_TABLE_POS + 4092], eax   ; 索引 1023 指向页目录自身

    ; 下面创建页表项 (PTE)
    mov ecx, 256                ; 1MB 低端内存 / 每页大小 4KB = 256
    mov esi, 0
    mov edx, PG_US_U | PG_RW_W | PG_P      ; 属性为 7: US=1, RW=1, P=1
.create_pte:
    mov [ebx + esi*4], edx      ; ebx 为第一个页表的地址 0x101000
    add edx, 4096               ; 指向下一个物理页
    inc esi
    loop .create_pte

    ; 创建内核其他页表的 PDE (索引 769~1022)
    mov eax, PAGE_DIR_TABLE_POS
    add eax, 0x2000             ; 此时 eax 为第二个页表的位置 (0x102000)
    or eax, PG_US_U | PG_RW_W | PG_P
    mov ebx, PAGE_DIR_TABLE_POS
    mov ecx, 254                ; 索引 769~1022，共 254 个
    mov esi, 769
.create_kernel_pde:
    mov [ebx + esi*4], eax
    inc esi
    add eax, 0x1000             ; 下一个页表位置 (+4KB)
    loop .create_kernel_pde

    ret

; ==========================================
; 7. 按 ELF 程序头把 kernel.bin 的段拷到链接地址
; ==========================================
kernel_init:
    xor eax, eax
    xor ebx, ebx                     ; ebx 记录程序头表地址
    xor ecx, ecx                     ; cx 记录程序头数量
    xor edx, edx                     ; dx 记录程序头大小

    mov dx, [KERNEL_BIN_BASE_ADDR + 42]    ; e_phentsize，程序头大小
    mov ebx, [KERNEL_BIN_BASE_ADDR + 28]   ; e_phoff，程序头表在文件中的偏移
    add ebx, KERNEL_BIN_BASE_ADDR          ; 程序头表的物理地址

    mov cx, [KERNEL_BIN_BASE_ADDR + 44]    ; e_phnum，程序头数量

.each_segment:
    cmp byte [ebx + 0], PT_NULL      ; 未使用的程序头跳过
    je .PTNULL

    ; 按从右往左的顺序压 mem_cpy 的参数
    push dword [ebx + 16]            ; p_filesz，size
    mov eax, [ebx + 4]               ; p_offset
    add eax, KERNEL_BIN_BASE_ADDR    ; 该段在内存里的源地址
    push eax                         ; src
    push dword [ebx + 8]             ; p_vaddr，目的地址
    call mem_cpy
    add esp, 12                      ; 清掉三个参数

.PTNULL:
    add ebx, edx                     ; 下一个程序头
    loop .each_segment
    ret

; ==========================================
; 逐字节拷贝 mem_cpy(dst, src, size)
; 参数从栈上取
; ==========================================
mem_cpy:
    cld
    push ebp
    mov ebp, esp
    push ecx                         ; rep 用到了 ecx，外层循环的 ecx 得留着
    mov edi, [ebp + 8]               ; dst
    mov esi, [ebp + 12]              ; src
    mov ecx, [ebp + 16]              ; size
    rep movsb
    pop ecx
    pop ebp
    ret

loadermsg db '2 loader in real.' ; 注意：原书这里放在了最后，大小写和标点不要错
memmsg db 'total mem = 0x'
memmsg_len equ $ - memmsg