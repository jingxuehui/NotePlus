#import "ScintillaBridge.h"

/*
 * 桥接层采用“通用消息”策略：Swift 侧只调用 NPBridgeSendCommand /
 * NPBridgeQueryCommand，不为 600+ 个 SCI_* 消息逐个包装。高频操作在
 * Engine 层再做强类型封装。
 *
 * 当前构建未随仓库携带 Scintilla 源码，因此提供可编译的 stub 实现；
 * 按 Docs/开发依据.md 接入 Scintilla/Lexilla 后，取消 Package.swift 中
 * NP_SCINTILLA_DISABLED 定义并实现下方分支即可，Swift 侧无需改动。
 */

static uintptr_t NPBridgeCurrentHandle = 0;

const char *NPBridgeStatus(void) {
#ifdef NP_SCINTILLA_ENABLED
    return NPBridgeCurrentHandle != 0 ? "ready" : "unregistered";
#else
    return "stub";
#endif
}

void NPBridgeSendCommand(uintptr_t handle, int message, uintptr_t wParam, uintptr_t lParam) {
#ifdef NP_SCINTILLA_ENABLED
    if (handle == 0) { return; }
    // id<ScintillaProtocol> view = (id<ScintillaProtocol>)handle;
    // [view sendMessage:message wParam:wParam lParam:lParam];
    (void)message; (void)wParam; (void)lParam;
#else
    (void)handle; (void)message; (void)wParam; (void)lParam;
#endif
}

uintptr_t NPBridgeQueryCommand(uintptr_t handle, int message, uintptr_t wParam, uintptr_t lParam) {
#ifdef NP_SCINTILLA_ENABLED
    if (handle == 0) { return 0; }
    // return [view sendMessage:message wParam:wParam lParam:lParam];
    (void)message; (void)wParam; (void)lParam;
    return 0;
#else
    (void)handle; (void)message; (void)wParam; (void)lParam;
    return 0;
#endif
}

void NPBridgeRegisterView(uintptr_t handle) {
    NPBridgeCurrentHandle = handle;
}
