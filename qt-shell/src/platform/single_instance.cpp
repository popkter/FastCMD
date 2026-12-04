#include "single_instance.h"

#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QJsonDocument>
#include <QThread>

#ifdef Q_OS_WIN
#include <windows.h>

namespace {
constexpr ULONG_PTR activationTag = 0x50544C32;
constexpr DWORD maxPayload = 64 * 1024;
constexpr wchar_t serverClass[] = L"PopToolsWorkbenchActivationV2";
LRESULT CALLBACK activationProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
    if (message == WM_NCCREATE) {
        const auto *create = reinterpret_cast<CREATESTRUCTW *>(lp);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    } else if (message == WM_COPYDATA) {
        auto *lock = reinterpret_cast<SingleInstanceLock *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        const auto *data = reinterpret_cast<const COPYDATASTRUCT *>(lp);
        if (!lock || !data || data->dwData != activationTag || !data->lpData ||
            data->cbData == 0 || data->cbData > maxPayload) return FALSE;
        const auto doc = QJsonDocument::fromJson(QByteArray(
            static_cast<const char *>(data->lpData), static_cast<qsizetype>(data->cbData)));
        if (!doc.isObject()) return FALSE;
        const auto payload = doc.object();
        QMetaObject::invokeMethod(lock, [lock, payload] { emit lock->activationReceived(payload); }, Qt::QueuedConnection);
        return TRUE;
    }
    return DefWindowProcW(hwnd, message, wp, lp);
}
}
#endif

SingleInstanceLock::SingleInstanceLock(const QString &lockPath, QObject *parent) : QObject(parent) {
    const QFileInfo info(lockPath);
    QDir().mkpath(info.absolutePath());
    const QString canonical = QFileInfo(info.absolutePath()).canonicalFilePath();
    const QString identity = QDir(canonical.isEmpty() ? info.absolutePath() : canonical).filePath(info.fileName());
    m_identity = QStringLiteral("PopTools-v2-") + QString::fromLatin1(
        QCryptographicHash::hash(identity.toCaseFolded().toUtf8(), QCryptographicHash::Sha256).toHex());
#ifndef Q_OS_WIN
    m_lock = std::make_unique<QLockFile>(info.absoluteFilePath());
#endif
}

SingleInstanceLock::~SingleInstanceLock() {
#ifdef Q_OS_WIN
    if (m_server) DestroyWindow(reinterpret_cast<HWND>(m_server));
    if (m_mutex) CloseHandle(reinterpret_cast<HANDLE>(m_mutex));
#endif
}

bool SingleInstanceLock::tryAcquire() {
    if (m_acquired) return true;
#ifdef Q_OS_WIN
    const auto name = QStringLiteral("Local\\") + m_identity;
    const HANDLE handle = CreateMutexW(nullptr, FALSE, reinterpret_cast<LPCWSTR>(name.utf16()));
    if (!handle) return false;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(handle);
        return false;
    }
    m_mutex = reinterpret_cast<quintptr>(handle);
    m_acquired = true;
#else
    m_acquired = m_lock->tryLock(0);
#endif
    return m_acquired;
}

bool SingleInstanceLock::startActivationServer() {
    if (!m_acquired) return false;
#ifdef Q_OS_WIN
    if (m_server) return true;
    WNDCLASSW cls{};
    cls.lpfnWndProc = activationProc;
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpszClassName = serverClass;
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
    const auto hwnd = CreateWindowExW(0, serverClass, reinterpret_cast<LPCWSTR>(m_identity.utf16()),
        0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, cls.hInstance, this);
    m_server = reinterpret_cast<quintptr>(hwnd);
    return hwnd != nullptr;
#else
    return true;
#endif
}

bool SingleInstanceLock::activateRunningInstance(const QJsonObject &payload) {
#ifdef Q_OS_WIN
    const QByteArray bytes = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    if (bytes.isEmpty() || bytes.size() > static_cast<qsizetype>(maxPayload)) return false;
    QElapsedTimer timer;
    timer.start();
    while (timer.elapsed() < 5000) {
        const HWND target = FindWindowExW(HWND_MESSAGE, nullptr, serverClass,
            reinterpret_cast<LPCWSTR>(m_identity.utf16()));
        if (target) {
            DWORD pid = 0;
            GetWindowThreadProcessId(target, &pid);
            if (pid) AllowSetForegroundWindow(pid);
            COPYDATASTRUCT data{activationTag, static_cast<DWORD>(bytes.size()), const_cast<char *>(bytes.constData())};
            DWORD_PTR result = 0;
            if (SendMessageTimeoutW(target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                SMTO_ABORTIFHUNG | SMTO_BLOCK, 500, &result) && result) return true;
        }
        QThread::msleep(50);
    }
#else
    Q_UNUSED(payload);
#endif
    return false;
}

