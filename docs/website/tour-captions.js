"use strict";

// Mirror the two bundled WebVTT files for file:// playback. Chromium blocks
// local cross-origin track loads; HTTP(S) uses the original native VTT track.
(() => {
  const cues = {
  "directory-tour": [
    [
      0.0,
      3.8,
      "这三行 Python 会列出 Day1 目录里的日志文件。\n先在终端中把三行代码一起选中。",
      ""
    ],
    [
      3.8,
      9.0,
      "右键点击选区，选择「添加到自定义脚本」。",
      ""
    ],
    [
      9.0,
      13.6,
      "编辑器已经带入这三行代码。\n给脚本取名「查找日志」。",
      ""
    ],
    [
      13.6,
      18.4,
      "打开「运行方式」，选 Python。",
      ""
    ],
    [
      18.4,
      22.1,
      "现在要让目录可以更换。\n在第二行选中引号里的路径，保留两端的引号。",
      ""
    ],
    [
      22.1,
      26.0,
      "点击「插入参数」，选择「选择文件夹」。",
      "line:36%"
    ],
    [
      26.0,
      31.8,
      "将选中的参数名改成「日志目录」。\n代码里的固定路径就变成了 ${日志目录@dir}。",
      ""
    ],
    [
      31.8,
      35.0,
      "点击右下角的「创建」，保存脚本。",
      "line:72%"
    ],
    [
      35.0,
      40.4,
      "进入左侧「自定义」。选中「查找日志」后，\n右侧会出现名为「日志目录」的输入框。",
      ""
    ],
    [
      40.4,
      44.0,
      "在这里填入 Day1 的目录路径。",
      ""
    ],
    [
      44.0,
      48.0,
      "点击输入框旁的「设为默认值」。\n下次打开脚本时，目录会自动填好。",
      ""
    ],
    [
      48.0,
      50.6,
      "点击窗口上方的「运行脚本」。",
      ""
    ],
    [
      50.6,
      54.64,
      "控制台列出 Day1 的两个日志文件\napplication.log 和 network.log。",
      ""
    ]
  ],
  "script-tour": [
    [
      0.0,
      3.17,
      "在 PowerShell 输入 write-Output (6 * 7)，回车得到 42。",
      ""
    ],
    [
      3.348,
      5.714,
      "拖选刚才的命令，跳过提示符和输出。",
      ""
    ],
    [
      5.848,
      9.241,
      "右键选择「添加到自定义脚本」，命令会填入编辑器。",
      ""
    ],
    [
      9.286,
      12.991,
      "把命令名称填为「乘法计算」，运行方式保留 PowerShell。",
      ""
    ],
    [
      13.527,
      16.875,
      "选中数字 6，点击「插入参数」，再选「整数」。",
      ""
    ],
    [
      16.92,
      20.848,
      "把参数命名为「乘数」，保留默认值 6。",
      ""
    ],
    [
      20.937,
      23.884,
      "点击「创建」，然后打开「自定义」。",
      ""
    ],
    [
      23.929,
      28.393,
      "打开「乘法计算」，可以看到默认值为 6 的「乘数」输入框。",
      ""
    ],
    [
      28.527,
      31.786,
      "把「乘数」改成 12，点击运行按钮。",
      ""
    ],
    [
      31.964,
      34.107,
      "控制台显示 84。",
      ""
    ],
    [
      34.196,
      36.295,
      "把乘数改成 24，再运行一次。",
      ""
    ],
    [
      36.473,
      38.545,
      "控制台追加结果 168。",
      ""
    ]
  ]
};
  const initialized = new WeakSet();
  window.attachLocalTourCaptions = (player, film) => {
    if (location.protocol !== "file:" || !window.VTTCue || !cues[film]) return;
    // addTextTrack works on local files without fetch or network access.
    if (initialized.has(player)) {
      const existing = Array.from(player.textTracks).find(track => track.label === "简体中文（本地）");
      if (existing) {
        for (const cue of Array.from(existing.cues || [])) existing.removeCue(cue);
        for (const row of cues[film]) addCue(existing, row);
        existing.mode = "showing";
        return;
      }
    }
    player.querySelectorAll("track").forEach(track => track.remove());
    const track = player.addTextTrack("captions", "简体中文（本地）", "zh");
    track.mode = "showing";
    cues[film].forEach(row => addCue(track, row));
    initialized.add(player);
  };
  function addCue(track, [start, end, text, setting]) {
    const cue = new VTTCue(start, end, text);
    if (setting.startsWith("line:") && setting.endsWith("%")) {
      cue.snapToLines = false;
      cue.line = Number(setting.slice(5,-1));
    }
    track.addCue(cue);
  }
  document.querySelectorAll(".theater video").forEach(player => {
    window.attachLocalTourCaptions(player, player.closest("[data-film]").dataset.film);
  });
})();
