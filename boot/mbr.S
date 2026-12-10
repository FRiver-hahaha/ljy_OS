;主引导程序
%include "boot.inc"
SECTION MBR vstart=0x7c00
    mov ax,cs
    mov ds,ax
    mov es,ax
    mov ss,ax
    mov fs,ax
    mov sp,0x7c00
    mov ax,0xb800
    mov gs,ax


;AL = 上卷的行数
;BH = 上卷行属性
;(CL,CH) = 窗口左上角的(X,Y)位置
;(DL,DH) = 窗口右下角的(X,Y)位置
;无返回值:
    mov ax, 0x600
    mov bx, 0x700
    mov cx, 0           ; 左上角: (0, 0)
    mov dx, 0x184f      ; 右下角: (80,25),
                        ; VGA 文本模式中，一行只能容纳 80 个字符，共 25 行。
                        ; 下标从 0 开始，所以 0x18=24, 0x4f=79
    int 0x10     

    mov byte [gs:0x00], '1'
    mov byte [gs:0x01], 0xA4  ; 属性 0xA4：红字绿底，闪烁
    
    mov byte [gs:0x02], ' '
    mov byte [gs:0x03], 0xA4

    mov byte [gs:0x04], 'M'
    mov byte [gs:0x05], 0xA4

    mov byte [gs:0x06], 'B'
    mov byte [gs:0x07], 0xA4

    mov byte [gs:0x08], 'R'
    mov byte [gs:0x09], 0xA4

    mov eax, LOADER_START_SECTOR
    mov bx, LOADER_BASE_ADDR
    mov cx, 4
    call rd_disk_m_16

    jmp LOADER_BASE_ADDR 

rd_disk_m_16: ;以LBA方式读取硬盘
    mov esi, eax
    mov di, cx

    mov dx, 0x1f2
    mov al, cl
    out dx, al
    
    mov eax, esi

    ; 写入 0~7 位
    mov dx, 0x1f3
    out dx, al

    ; 写入 8~15 位
    mov cl, 8
    shr eax, cl
    mov dx, 0x1f4
    out dx, al

    ; 写入 16~23 位
    shr eax, cl
    mov dx, 0x1f5
    out dx, al

    ; 写入 24~27 位，同时设置第 4 位为 1（主盘），第 6 位为 1（LBA 模式）
    shr eax, cl
    and al, 0x0f     
    or  al, 0xe0     
    mov dx, 0x1f6
    out dx, al

    mov dx, 0x1f7
    mov al, 0x20
    out dx, al

.not_ready:
    nop
    in al, dx           ; 从 0x1f7 端口读取状态
    and al, 0x88        ; 保留第 3 位(DRQ)和第 7 位(BSY)
    cmp al, 0x08        ; 判断是否准备好 (仅 DRQ 为 1)
    jnz .not_ready      ; 如果未准备好，继续等待

    ; 第 5 步：从 0x1f0 端口读数据
    mov ax, di          ; di 是要读的扇区数
    mov dx, 256         ; 1 个扇区 512 字节，每次读一个字(2字节)，共需 256 次
    mul dx              ; ax = ax * dx，计算总读取次数
    mov cx, ax          ; cx 用作 loop 循环计数器

    mov dx, 0x1f0       ; 0x1f0 数据端口

.go_on_read:
    in ax, dx           ; 从端口读入 2 字节
    mov [bx], ax        ; 写入内存
    add bx, 2           ; 内存地址 +2
    loop .go_on_read    ; 循环直到 cx 为 0

    ret                 ; 子程序返回
    
    times 510-($-$$) db 0
    db 0x55,0xaa
