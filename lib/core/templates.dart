/// 首次启动写进词条库的模板。它们和自己建的词条完全一样，可以改、可以删。
library;

const templateSpecs = <Map<String, dynamic>>[
  {
    'name': '健康', 'icon': '🌿', 'goal': '早睡早起、规律运动、吃得干净——之后每周都要带着的底层词条',
    'items': [
      {'type': 'time', 'title': '入睡', 'target_op': 'lte', 'target': '23:00', 'overnight': true},
      {'type': 'time', 'title': '起床', 'target_op': 'lte', 'target': '07:00'},
      {'type': 'timer', 'title': '有氧运动', 'target_op': 'gte', 'target': 20},
      {'type': 'timer', 'title': '无氧/力量训练', 'target_op': 'gte', 'target': 15},
      {'type': 'check', 'title': '饮食健康（少油少糖不暴食）'},
      {'type': 'number', 'title': '体重', 'unit': 'kg', 'target_op': 'none', 'agg': 'last'},
    ],
  },
  {
    'name': '专注', 'icon': '🎯', 'goal': '断开通讯、短视频和游戏，带着问题只做当前的高价值事情',
    'items': [
      {'type': 'usage', 'title': '通讯（微信/QQ）', 'mode': 'max', 'target': 30, 'apps_hint': ['微信', 'QQ']},
      {'type': 'usage', 'title': '短视频', 'mode': 'max', 'target': 0, 'apps_hint': ['抖音', '快手', 'B站', '小红书']},
      {'type': 'usage', 'title': '游戏', 'mode': 'max', 'target': 0, 'apps_hint': []},
      {'type': 'timer', 'title': '带着问题专注', 'target_op': 'gte', 'target': 180, 'need_question': true, 'energy': true},
      {'type': 'check', 'title': '只做了高价值的事（Python/英语/学习/阅读）'},
    ],
  },
  {
    'name': '高精力', 'icon': '⚡', 'goal': '测出自己的精力持续时长，并一步步拉长到极限',
    'items': [
      {'type': 'timer', 'title': '精力计时（累了就停）', 'target_op': 'gte', 'target': 90, 'need_question': true, 'energy': true},
      {'type': 'rating', 'title': '今天精力状态', 'target_op': 'gte', 'target': 4},
      {'type': 'timer', 'title': '午睡', 'target_op': 'none'},
    ],
  },
  {
    'name': '阅读', 'icon': '📖', 'goal': '每天读有价值的书，读完能说出收获',
    'items': [
      {'type': 'number', 'title': '阅读页数', 'unit': '页', 'target_op': 'gte', 'target': 30, 'agg': 'sum'},
      {'type': 'timer', 'title': '阅读时长', 'target_op': 'gte', 'target': 45},
      {'type': 'check', 'title': '写下一句收获'},
    ],
  },
  {
    'name': '脑训练', 'icon': '🧠', 'goal': '用训练软件做记忆和注意力训练，成绩手动记或截图识别',
    'items': [
      {'type': 'usage', 'title': '训练软件使用', 'mode': 'min', 'target': 20, 'apps_hint': []},
      {'type': 'number', 'title': 'N-back 最高级别', 'unit': '级', 'target_op': 'none', 'agg': 'max'},
      {'type': 'number', 'title': '舒尔特 5×5 用时', 'unit': '秒', 'target_op': 'none', 'agg': 'min'},
    ],
  },
  {
    'name': '计算', 'icon': '🧮', 'goal': '提高心算和笔算的速度与准确率',
    'items': [
      {'type': 'timer', 'title': '计算练习', 'target_op': 'gte', 'target': 15},
      {'type': 'number', 'title': '正确率', 'unit': '%', 'target_op': 'gte', 'target': 95, 'agg': 'last'},
      {'type': 'number', 'title': '100 题用时', 'unit': '秒', 'target_op': 'none', 'agg': 'min'},
    ],
  },
  {
    'name': '脑算力', 'icon': '💡', 'goal': '做有难度的数学/物理题，锻炼长链条推理',
    'items': [
      {'type': 'number', 'title': '难题数量', 'unit': '道', 'target_op': 'gte', 'target': 3, 'agg': 'sum'},
      {'type': 'timer', 'title': '不看答案死磕', 'target_op': 'gte', 'target': 40, 'need_question': true},
    ],
  },
  {
    'name': '聪慧游戏训练', 'icon': '♟️', 'goal': '用益智游戏（数独、围棋、象棋等）训练思维，有节制',
    'items': [
      {'type': 'timer', 'title': '益智游戏', 'target_op': 'gte', 'target': 20},
      {'type': 'number', 'title': '今日最好成绩', 'unit': '', 'target_op': 'none', 'agg': 'max'},
      {'type': 'check', 'title': '复盘一局'},
    ],
  },
  {
    'name': '金融模拟战', 'icon': '📈', 'goal': '在模拟盘里练交易纪律：先写计划再下单',
    'items': [
      {'type': 'check', 'title': '下单前写好交易计划'},
      {'type': 'number', 'title': '模拟盘收益率', 'unit': '%', 'target_op': 'none', 'agg': 'last'},
      {'type': 'check', 'title': '收盘后复盘'},
    ],
  },
  {
    'name': '反应力', 'icon': '🏓', 'goal': '用反应测试软件训练，记录平均反应时间',
    'items': [
      {'type': 'number', 'title': '平均反应时间', 'unit': '毫秒', 'target_op': 'none', 'agg': 'min'},
      {'type': 'timer', 'title': '反应训练', 'target_op': 'gte', 'target': 10},
    ],
  },
  {
    'name': '果断', 'icon': '⚔️', 'goal': '遇事限时做决定，事后复盘决定的质量',
    'items': [
      {'type': 'number', 'title': '限时做出的决定', 'unit': '个', 'target_op': 'gte', 'target': 3, 'agg': 'sum'},
      {'type': 'rating', 'title': '决定质量自评', 'target_op': 'gte', 'target': 3},
      {'type': 'check', 'title': '没有拖延做决定'},
    ],
  },
  {
    'name': '顺序', 'icon': '🧭', 'goal': '每天先排好顺序，再按顺序一件件做完，不跳来跳去',
    'items': [
      {'type': 'check', 'title': '早上排好今日顺序'},
      {'type': 'number', 'title': '按顺序完成的事项', 'unit': '件', 'target_op': 'gte', 'target': 3, 'agg': 'sum'},
      {'type': 'check', 'title': '中途没有跳去做别的'},
    ],
  },
  {
    'name': '安静', 'icon': '🍃', 'goal': '每天留出不碰手机的安静时间，静坐、发呆、深呼吸',
    'items': [
      {'type': 'timer', 'title': '无手机静坐', 'target_op': 'gte', 'target': 15},
      {'type': 'rating', 'title': '内心平静程度', 'target_op': 'none'},
    ],
  },
  {
    'name': '英语', 'icon': '🔤', 'goal': '每天有输入有输出：听读 + 说写',
    'items': [
      {'type': 'timer', 'title': '英语输入（听/读）', 'target_op': 'gte', 'target': 30},
      {'type': 'timer', 'title': '英语输出（说/写）', 'target_op': 'gte', 'target': 15},
      {'type': 'number', 'title': '新学单词', 'unit': '个', 'target_op': 'gte', 'target': 20, 'agg': 'sum'},
    ],
  },
  {
    'name': '体质', 'icon': '💪', 'goal': '提升力量和心肺，用数字看到进步',
    'items': [
      {'type': 'number', 'title': '俯卧撑', 'unit': '个', 'target_op': 'gte', 'target': 50, 'agg': 'sum'},
      {'type': 'number', 'title': '跑步距离', 'unit': '公里', 'target_op': 'gte', 'target': 3, 'agg': 'sum'},
      {'type': 'number', 'title': '静息心率', 'unit': '次/分', 'target_op': 'none', 'agg': 'last'},
    ],
  },
  {
    'name': '创造', 'icon': '🎨', 'goal': '每天产出一个作品：代码、文章、笔记、设计都算',
    'items': [
      {'type': 'check', 'title': '今天产出了一个作品'},
      {'type': 'timer', 'title': '创作时长', 'target_op': 'gte', 'target': 30},
    ],
  },
];
