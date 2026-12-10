package com.leadaxe.lxbox.vpn

/// Дескриптор туннеля и запрет открывать новый после остановки.
///
/// Гонка, которую он закрывает (10.12.2026, телефон владельца): автоперезапуск
/// после смены настроек идёт перезагрузкой на месте — ядро закрывает прежний
/// экземпляр и снова зовёт `openTun`, то есть `establish()`. Если в ту же
/// секунду пришёл Stop, `doStop` закрывал дескриптор РАНЬШЕ, чем перезагрузка
/// открывала новый. Новый ложился в поле сервиса, и закрыть его было уже
/// некому: приложение показывало «Stopped», а системный VPN Android оставался
/// поднятым и глушил весь трафик телефона до следующего Start/Stop.
///
/// Правило: закрытие на любом пути остановки ([closeForStop]) запрещает
/// принимать новые дескрипторы до следующего старта ([allow]). Дескриптор,
/// открытый после запрета, закрывается сразу ([adopt] возвращает false).
/// Проверка запрета и запись дескриптора — под одним замком с закрытием,
/// иначе остаётся окно «проверил → остановка закрыла → записал».
///
/// [T] — `ParcelFileDescriptor` в сервисе; обобщение — ради JVM-теста гонки.
class TunFdGate<T : Any>(private val close: (T) -> Unit) {
    private val lock = Any()
    private var current: T? = null
    private var stopped = false

    /// Новый старт туннеля: дескрипторы снова принимаются.
    fun allow() {
        synchronized(lock) { stopped = false }
    }

    /// Принять дескриптор, открытый ядром. Прежний (перезагрузка на месте)
    /// закрывается. После остановки новый закрывается сразу, и ответ — false:
    /// туннель не должен подняться.
    fun adopt(fd: T): Boolean {
        var stale: T? = null
        val accepted = synchronized(lock) {
            if (stopped) {
                false
            } else {
                stale = current
                current = fd
                true
            }
        }
        if (!accepted) {
            runCatching { close(fd) }
            return false
        }
        stale?.let { if (it !== fd) runCatching { close(it) } }
        return true
    }

    /// Остановка: забрать текущий дескриптор (закрывает вызывающий — ради
    /// своей строки журнала) и запретить новые до [allow].
    fun closeForStop(): T? = synchronized(lock) {
        stopped = true
        val fd = current
        current = null
        fd
    }

    /// Текущий дескриптор без изменения состояния (для статуса и журнала).
    fun peek(): T? = synchronized(lock) { current }
}
