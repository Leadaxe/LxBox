# Обратные вызовы ядра (мост sing-ffi, 1.15). R8 сливает лямбды одинаковой
# формы, и обработчики всех вызовов libbox вместе с посторонними оказываются в
# одном методе на тысячи инструкций. На Android 8 JIT собирает его с ошибкой:
# через минуты работы findConnectionOwner каждый раз падает, владелец соединения
# неизвестен, и соединения идут по правилу Unknown traffic.
# Вторая половина — disableHorizontalClassMerging в gradle.properties.
-keep class io.nekohasekai.libbox.** { *; }
-keep class com.leadaxe.lxbox.vpn.PlatformInterfaceWrapper { *; }
