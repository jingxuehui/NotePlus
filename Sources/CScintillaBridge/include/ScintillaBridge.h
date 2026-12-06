#ifndef NOTEPLUS_SCINTILLA_BRIDGE_H
#define NOTEPLUS_SCINTILLA_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 返回当前桥接实现状态。值为 "stub" 表示尚未接入 Scintilla；"ready" 表示可用。 */
const char *NPBridgeStatus(void);

/* 通用消息发送，对应 Scintilla 的 SCI_* 无返回值消息。 */
void NPBridgeSendCommand(uintptr_t handle, int message, uintptr_t wParam, uintptr_t lParam);

/* 通用消息查询，对应 Scintilla 的 SCI_* 有返回值消息。 */
uintptr_t NPBridgeQueryCommand(uintptr_t handle, int message, uintptr_t wParam, uintptr_t lParam);

/* 由宿主在拿到 ScintillaView 后注册，handle 为 Objective-C 对象指针。 */
void NPBridgeRegisterView(uintptr_t handle);

#ifdef __cplusplus
}
#endif

#endif
