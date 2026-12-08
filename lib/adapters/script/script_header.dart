/// 从脚本头部注释解析作者声明的元信息（对齐 Any Listen 的音源展示）。
///
/// LX / MusicFree 脚本普遍采用如下约定：
/// ```js
/// /*!
///  * @name 星海音乐源
///  * @description GDAPI | 聚合 | 全平台支持24FLAC
///  * @version 3.2.12
///  * @author 万去了
///  */
/// ```
/// 纯文本解析，不执行脚本，避免把不可信脚本的解析提前到沙箱之外。
class ScriptHeaderInfo {
  final String name;
  final String description;
  final String version;
  final String author;

  const ScriptHeaderInfo({
    this.name = '',
    this.description = '',
    this.version = '',
    this.author = '',
  });

  bool get hasAny =>
      name.isNotEmpty ||
      description.isNotEmpty ||
      version.isNotEmpty ||
      author.isNotEmpty;

  static final RegExp _tag = RegExp(
    r'@(name|description|version|author)\s+([^\r\n*]+)',
    caseSensitive: false,
  );

  /// 只扫描脚本开头 [maxChars] 字符内的注释块：
  /// 避免把混淆脚本正文里偶然出现的 `@version` 当成元信息。
  static ScriptHeaderInfo parse(String source, {int maxChars = 2048}) {
    final head = source.length > maxChars ? source.substring(0, maxChars) : source;
    String name = '';
    String description = '';
    String version = '';
    String author = '';
    for (final m in _tag.allMatches(head)) {
      final key = m.group(1)!.toLowerCase();
      final value = m.group(2)!.trim();
      switch (key) {
        case 'name':
          if (name.isEmpty) name = value;
        case 'description':
          if (description.isEmpty) description = value;
        case 'version':
          if (version.isEmpty) version = value;
        case 'author':
          if (author.isEmpty) author = value;
      }
    }
    return ScriptHeaderInfo(
      name: name,
      description: description,
      version: version,
      author: author,
    );
  }
}
