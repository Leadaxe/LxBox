import '../../../models/source_chain.dart';

/// §393 C — цепочка для `/chains/*`: поля источника (`tag`, `enabled`;
/// `label` у цепочки упразднён §594) и канон `source_chain.schema.json` ([SourceChain.toCanonJson]).
///
/// Места в ответе нет (§439 §3.4): порядок цепочек — порядок списка
/// `GET /chains`, как порядок записей хранения.
///
/// Ответ собирается здесь, а не из записи хранения (`chainToRecord`): форма
/// хранения меняется отдельно от формы Debug API.
Map<String, Object?> serializeChain(SourceChain c) => {
      'tag': c.tag,
      'enabled': c.enabled,
      // Папка, в которой лежит цепочка; нет поля — корень списка.
      if (c.inFolder) 'folder_id': c.folderId,
      ...c.toCanonJson(),
      // Почему ядро не приняло выключенную страховкой; только для чтения.
      for (final w in c.warnings)
        if (w.isCoreRejected) 'core_rejected': w.reason,
    };
