/**
 * MyMusic 脚本音源示例（MusicFree 风格约定）
 *
 * 用法：设置 → 音源管理 → 「导入 MusicFree 脚本」选择本文件。
 * 本示例仅演示接口约定，不包含真实音源 API；搜索会返回两条演示数据。
 *
 * 宿主注入的能力：
 *   - fetch(url, options)      网络请求（支持 HTTPS，走宿主代理）
 *   - mymusic.md5(s) / mymusic.sha256(s)   摘要计算
 *   - mymusic.log(...)         日志
 *
 * 必须导出：module.exports = { search, getMediaSource, getLyric }
 */

module.exports = {
  platform: '示例音源',

  async search(query) {
    // query = { keyword: string, page: number, type: 'song'|'album'|'artist'|'playlist' }
    const keyword = query.keyword || '';

    // 真实音源在这里调用 API，例如：
    // const resp = await fetch(`https://api.example.com/search?q=${encodeURIComponent(keyword)}`);
    // const json = await resp.json();
    // return json.data.map(item => ({ id, title, artist, album, duration, artwork }));

    return [
      {
        id: 'demo-1',
        title: `【演示】${keyword} 搜索结果一`,
        artist: '演示歌手',
        album: '演示专辑',
        duration: 245000,
        artwork: '',
        quality: 'high',
      },
      {
        id: 'demo-2',
        title: `【演示】${keyword} 搜索结果二`,
        artist: '另一位歌手',
        duration: 198000,
        quality: 'medium',
      },
    ];
  },

  async getMediaSource(musicItem, quality) {
    // musicItem 含 { id, title, artist, album, duration, source }
    // 真实音源在这里解析播放地址，例如：
    // const resp = await fetch(`https://api.example.com/url?id=${musicItem.id}`);
    // const json = await resp.json();
    // return { url: json.data.url, headers: { Referer: 'https://example.com' } };

    // 演示：返回一个公开可用的测试音频（无明显版权争议的短音频）
    return {
      url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
      headers: {},
    };
  },

  async getLyric(musicItem) {
    // 返回 { lrc, qrc?, translation? } 或 lrc 字符串
    return {
      lrc: '[00:00.00]这是演示歌词\n[00:05.00]来自示例音源\n[00:10.00]导入真实脚本后会自动替换',
    };
  },
};
