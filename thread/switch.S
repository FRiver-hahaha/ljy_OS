[bits 32]
section .text
global switch_to
switch_to:
    ; 栈中此处是返回地址
    push esi
    push edi
    push ebx
    push ebp

    mov eax, [esp + 20]         ; 得到栈中的参数 cur (第一个参数)
    mov [eax], esp              ; 保存当前线程的栈顶指针到 cur->self_kstack

    mov eax, [esp + 24]         ; 得到栈中的参数 next (第二个参数)
    mov esp, [eax]              ; 将 next 的栈顶指针恢复到 esp

    pop ebp
    pop ebx
    pop edi
    pop esi
    ret
