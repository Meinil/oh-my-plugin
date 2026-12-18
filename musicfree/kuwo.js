// 元力KW 1.1.0 可读修订版。原作者：公众号:科技长青&元力菌
// 本地版本不声明上游 srcUrl，避免更新时覆盖结构化歌词修复。
'use strict';

const axiosModule = require('axios');
const axios = axiosModule.default || axiosModule;
const he = require('he');
const pageSize = 30;
const searchUrl = 'http://search.kuwo.cn/r.s';
const playlistUrl = 'http://wapi.kuwo.cn/api/pc/classify/playlist/';
const pcVersion = 'MUSIC_9.1.1.2_BCS2';
const qualityLevels = { low: 'exhigh', standard: 'exhigh', high: 'lossless', super: 'lossless' };

async function get(url, params) {
  const response = await axios.get(url, { params });
  return response.data;
}

async function songInfo(song) {
  const result = await get('http://m.kuwo.cn/newh5/singles/songinfoandlrc', {
    musicId: song.id, httpStatus: 1,
  });
  return result?.data;
}

// 酷我返回十进制秒。先统一成绝对毫秒，两种歌词共用同一条时间轴。
function milliseconds(value) {
  if (typeof value !== 'number' && typeof value !== 'string') return null;
  const seconds = String(value).trim();
  if (!/^\d+(?:\.\d+)?$/.test(seconds)) return null;
  const ms = Math.round(Number(seconds) * 1000);
  return Number.isSafeInteger(ms) ? ms : null;
}

function lrcTime(ms) {
  const minutes = String(Math.floor(ms / 60000)).padStart(2, '0');
  const seconds = String(Math.floor(ms / 1000) % 60).padStart(2, '0');
  return minutes + ':' + seconds + '.' + String(ms % 1000).padStart(3, '0');
}

async function getLyric(song) {
  const rows = (await songInfo(song))?.lrclist;
  if (!Array.isArray(rows)) return null;

  const lines = [];
  const plain = [];
  for (const row of rows) {
    if (typeof row?.lineLyric !== 'string') continue;
    const original = row.lineLyric.replace(/[\r\n]+/g, ' ').trim();
    if (!original) continue;
    const start = milliseconds(row.time);
    if (start === null) plain.push(original);
    else lines.push({ start, original });
  }

  if (!lines.length) return plain.length ? { rawLrc: plain.join('\n') } : null;
  lines.sort((a, b) => a.start - b.start);
  const rawLrc = lines.map(line => '[' + lrcTime(line.start) + ']' + line.original).join('\n');
  return { lines, rawLrc };
}

async function getMediaSource(song, quality) {
  const result = await get('https://music.haitangw.cc/music/kw.php', {
    id: song.id, level: qualityLevels[quality],
  });
  return { url: result.data.url };
}

async function getMusicInfo(song) {
  const picture = (await songInfo(song))?.songinfo?.pic;
  return { artwork: picture?.replace(/(starheads|albumcover)\/\d+/, '$1/800') };
}

function albumCover(path) {
  const slash = path?.indexOf('/') ?? -1;
  if (slash !== -1) return 'https://img4.kuwo.cn/star/albumcover/1080' + path.slice(slash);
}

function decode(value) {
  return he.decode(value || '');
}

function musicItem(item) {
  return {
    id: item.id ?? item.musicrid, title: decode(item.name), artist: decode(item.artist),
    album: decode(item.album), albumId: item.albumid, artistId: item.artistid, formats: item.formats,
  };
}

function searchSong(item) {
  return {
    id: item.MUSICRID.replace('MUSIC_', ''), artwork: albumCover(item.web_albumpic_short),
    title: decode(item.NAME), artist: decode(item.ARTIST), album: decode(item.ALBUM),
    albumId: item.ALBUMID, artistId: item.ARTISTID, formats: item.FORMATS,
  };
}

function albumItem(item) {
  return {
    id: item.albumid, artist: decode(item.artist), title: decode(item.name),
    artwork: item.img ?? albumCover(item.pic), description: decode(item.info),
    date: item.pub, artistId: item.artistid,
  };
}

function artistItem(item) {
  return {
    id: item.ARTISTID, avatar: item.hts_PICPATH, name: decode(item.ARTIST),
    artistId: item.ARTISTID, description: decode(item.desc), worksNum: item.SONGNUM,
  };
}

function sheetItem(item) {
  return {
    id: item.playlistid, title: decode(item.name), artist: decode(item.nickname),
    artwork: item.pic, playCount: item.playcnt, description: decode(item.intro), worksNum: item.songnum,
  };
}

const searchTypes = { music: searchSong, album: albumItem, sheet: sheetItem, artist: artistItem };

async function search(query, page, type) {
  const params = {
    client: 'kt', all: query, pn: page - 1, rn: pageSize, encoding: 'utf8', rformat: 'json',
    ft: type === 'sheet' ? 'playlist' : type,
  };
  const options = type === 'music'
    ? { uid: 2574109560, ver: 'kwplayer_ar_8.5.4.2', vipver: 1, cluster: 0, strategy: 2012, vermerge: 1, mobi: 1 }
    : { itemset: 'web_2013', pcjson: 1 };
  const result = await get(searchUrl, { ...params, ...options });
  const items = type === 'album' ? result.albumlist : result.abslist;
  return { isEnd: (Number(result.PN) + 1) * result.RN >= result.TOTAL, data: items.map(searchTypes[type]) };
}

function pcQuery(params) {
  return get(searchUrl, {
    alflac: 1, show_copyright_off: 1, pcmp4: 1, encoding: 'utf8', plat: 'pc',
    thost: 'search.kuwo.cn', vipver: pcVersion, devid: '38668888', newver: 1, pcjson: 1,
    ...params,
  });
}

async function getArtistWorks(artist, page, type) {
  const albums = type === 'album';
  const result = await pcQuery({
    pn: page - 1, rn: pageSize, artistid: artist.id,
    stype: albums ? 'albumlist' : 'artist2music', sortby: albums ? 1 : 0,
  });
  const data = albums ? result.albumlist.map(albumItem) : result.musiclist.map(item => ({
    ...musicItem(item), id: item.musicrid, artwork: albumCover(item.web_albumpic_short),
  }));
  return { isEnd: (Number(result.pn) + 1) * pageSize >= result.total, data };
}

async function getAlbumInfo(album) {
  const result = await pcQuery({ pn: 0, rn: 100, albumid: album.id, stype: 'albuminfo', sortby: 0 });
  return {
    musicList: result.musiclist.map(item => ({
      ...musicItem(item), artwork: album.artwork ?? result.img, albumId: album.id,
    })),
  };
}

async function getTopLists() {
  const result = await get('http://wapi.kuwo.cn/api/pc/bang/list');
  return result.child.map(group => ({
    title: group.disname,
    data: group.child.map(item => ({
      id: item.sourceid, coverImg: item.pic5 ?? item.pic2 ?? item.pic,
      title: item.name, description: item.intro,
    })),
  }));
}

async function getTopListDetail(list) {
  const result = await get('http://kbangserver.kuwo.cn/ksong.s', {
    from: 'pc', fmt: 'json', pn: 0, rn: 80, type: 'bang', data: 'content', id: list.id,
    show_copyright_off: 0, pcmp4: 1, isbang: 1, userid: 0, httpStatus: 1,
  });
  return { ...list, musicList: result.musiclist.map(musicItem) };
}

async function sheetPage(id, page, size) {
  const result = await get('http://nplserver.kuwo.cn/pl.svc', {
    op: 'getlistinfo', pid: id, pn: page - 1, rn: size, encode: 'utf8',
    keyset: 'pl2012', vipver: pcVersion, newver: 1,
  });
  const musicList = (result.musiclist ?? result.musicList).map(musicItem);
  return { isEnd: !(page * size < Number(result.total)) || !musicList.length, musicList };
}

function getMusicSheetInfo(sheet, page) {
  return sheetPage(sheet.id, page, pageSize);
}

async function importMusicSheet(input) {
  const id = input.match(/https?:\/\/(?:www\.kuwo\.cn\/playlist_detail|m\.kuwo\.cn\/h5app\/playlist)\/(\d+)/)?.[1]
    ?? input.match(/^\s*(\d+)\s*$/)?.[1];
  if (!id) return;
  const songs = [];
  for (let page = 1; ; page++) {
    const result = await sheetPage(id, page, 80);
    songs.push(...result.musicList);
    if (result.isEnd) return songs;
    await new Promise(resolve => setTimeout(resolve, 200 + Math.random() * 100));
  }
}

async function getRecommendSheetTags() {
  const result = await get(playlistUrl + 'getTagList', {
    cmd: 'rcm_keyword_playlist', user: 0, prod: 'kwplayer_pc_9.0.5.0', vipver: '9.0.5.0',
    source: 'kwplayer_pc_9.0.5.0', loginUid: 0, loginSid: 0, appUid: 76039576,
  });
  const data = result.data.map(group => ({
    title: group.name,
    data: group.data.map(tag => ({ id: tag.id, digest: tag.digest, title: tag.name })),
  })).filter(group => group.data.length);
  const pinned = [
    { id: '1848', title: '翻唱' }, { id: '621', title: '网络' },
    { id: '146', title: '伤感' }, { id: '35', title: '欧美' },
  ].map(tag => ({ ...tag, digest: '10000' }));
  return { data, pinned };
}

async function getRecommendSheetsByTag(tag, page) {
  const params = { loginUid: 0, loginSid: 0, appUid: 76039576, pn: page - 1, rn: 20 };
  let result;
  if (!tag.id) {
    result = (await get('https://wapi.kuwo.cn/api/pc/classify/playlist/getRcmPlayList',
      { ...params, order: 'hot' })).data;
  } else if (tag.digest === '10000') {
    result = (await get(playlistUrl + 'getTagPlayList', { ...params, id: tag.id })).data;
  } else {
    const groups = await get('http://mobileinterfaces.kuwo.cn/er.s', {
      type: 'get_pc_qz_data', f: 'web', id: tag.id, prod: 'pc',
    });
    result = { total: 0, data: groups.flatMap(group => group.list) };
  }
  return {
    isEnd: page * params.rn >= result.total,
    data: result.data.map(item => ({
      title: item.name, artist: item.uname, id: item.id, artwork: item.img,
      playCount: item.listencnt, createUserId: item.uid,
    })),
  };
}

module.exports = {
  platform: '元力KW',
  author: '公众号:科技长青&元力菌',
  version: '1.1.1',
  cacheControl: 'no-cache',
  hints: {
    importMusicSheet: [
      '酷我APP：自建歌单-分享-复制试听链接，直接粘贴即可',
      'H5：复制URL并粘贴，或者直接输入纯数字歌单ID即可',
      '导入时间和歌单大小有关，请耐心等待',
    ],
  },
  supportedSearchType: Object.keys(searchTypes),
  search, getMediaSource, getMusicInfo, getAlbumInfo, getLyric, getArtistWorks,
  getTopLists, getTopListDetail, importMusicSheet, getRecommendSheetTags,
  getRecommendSheetsByTag, getMusicSheetInfo,
};
