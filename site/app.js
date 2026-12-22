(() => {
  const I18N = {
    zh: {
      "nav.simulator": "交互预览",
      "nav.widgets": "桌面小组件",
      "nav.drivers": "支持设备",
      "nav.architecture": "隐私架构",
      "nav.download": "下载 .DMG",
      "hero.badge": "macOS 14 Sonoma+ · Apple Silicon & Intel Universal",
      "hero.titleLead": "全生态与 2.4GHz 外设电量，",
      "hero.titleAccent": "一屏通透尽览。",
      "hero.subtitle":
        "采用原生 Apple Liquid Glass 光学设计语言，统一收纳 MacBook、iPhone、iPad、Apple Watch、AirPods、双模蓝牙键鼠与 40+ 品牌 2.4GHz 无线接收器。零输入监控 TCC 弹窗，主二进制零外网遥测符号。",
      "hero.brewTitle": "Homebrew Cask 一键安装",
      "hero.copyBtn": "复制命令",
      "hero.ctaReleases": "前往 GitHub Releases 下载",
      "hero.ctaSource": "浏览 Rust + Swift 6 源码",
      "metrics.drivers": "2.4GHz 厂商 HID 驱动家族",
      "metrics.tcc": "输入监控弹窗 & 外网符号",
      "metrics.ram": "纯原生 SwiftUI 常驻内存",
      "sim.tryHint": "点击卡片或圆环展开 72h 放电曲线 · 点击图钉同步状态栏：",
      "sim.mode8": "8 台聚光速览舱",
      "sim.mode3": "3 台极简直列",
      "popover.title": "设备电量",
      "popover.settings": "⚙ 设置…",
      "popover.hint": "点击卡片展开液态电量抽屉",
      "popover.quit": "退出",
      "widgets.tag": "WidgetKit & Sidebar Settings",
      "widgets.title": "三尺寸桌面小组件与现代侧边栏设置，全面对齐 Liquid Glass。",
      "widgets.desc":
        "主面板、偏好设置侧边栏与 Small / Medium / Large 桌面小组件共用同一套语义令牌与只读 72h 环形放电历史，支持单设备聚光灯、中号 2×2 四卡 Bento 网格与 macOS 壁纸失焦 Vibrant 融合模式。",
      "widgets.smallMeta": "单设备聚光灯 & 带短名 2×2 圆环矩阵",
      "widgets.mediumMeta": "2×2 双列四设备 Bento 网格（≤138pt 零裁切）",
      "widgets.headerTitle": "全生态电量",
      "settings.pill": "Sidebar Preferences & 2.4G Scanner",
      "settings.meta": "现代毛玻璃侧边栏 + 状态栏实时预览 + 30 秒未知 2.4GHz 差分扫描器",
      "settings.nav1": "通用与外观",
      "settings.nav2": "菜单栏与通知",
      "settings.nav3": "采集与 2.4G",
      "settings.nav4": "隐私与合规",
      "settings.scanTitle": "附近未识别 2.4G 接收器（0xFF00–0xFFFF）",
      "settings.scanSub":
        "30 秒开关机差分捕获特征字节，原始十六进制报文默认折叠，一键持久化绑定至 custom-profiles.v1.json。",
      "settings.zeroTcc": "零 Input Monitoring 权限",
      "drivers.tag": "Hardware Compatibility",
      "drivers.title": "覆盖 Apple 全生态、双模蓝牙与 37+ 套 2.4GHz 厂商协议。",
      "drivers.searchPlaceholder": "搜索品牌或协议（如 VGN, Logitech, Razer, AULA, AirPods）…",
      "arch.tag": "Zero-Compromise Engineering",
      "arch.title": "三条通过编译门禁锁死的隐私与系统红线。",
      "arch.p1Title": "零输入监控 TCC 弹窗",
      "arch.p1Desc":
        "Rust HID 采集引擎在枚举期硬性过滤 UsagePage >= 0xFF00 厂商自定义页并以共享句柄打开，永不触碰 0x0001 / 0x000C 标准键鼠输入页，杜绝键盘记录风险与官方驱动独占冲突。",
      "arch.p2Title": "主二进制零外网符号",
      "arch.p2Desc":
        "每次构建均通过 nm -u 审计 Mach-O 双架构切片，强制 URLSession / CFNetwork / nw_connection 符号计数为 0，连带 Cargo SPDX 门禁拦截一切 HTTP 客户端依赖。",
      "arch.p3Title": "双进程沙盒与诚实缓存",
      "arch.p3Desc":
        "内置有线充电伴生 PID 单卡自动折叠、浅休眠与冷启动防误报红标、Apple Watch 180 秒充电过期状态机及 14 套官方驱动争抢只读诊断。",
      "toast.copied": "已复制 Homebrew 安装命令",
    },
    en: {
      "nav.simulator": "Live Demo",
      "nav.widgets": "Widgets",
      "nav.drivers": "Supported Hardware",
      "nav.architecture": "Privacy & Security",
      "nav.download": "Download .DMG",
      "hero.badge": "macOS 14 Sonoma+ · Apple Silicon & Intel Universal",
      "hero.titleLead": "Every Apple & 2.4GHz battery,",
      "hero.titleAccent": "unified in Liquid Glass.",
      "hero.subtitle":
        "Native macOS Control Center battery monitor covering MacBook, iPhone, iPad, Apple Watch, AirPods, dual-mode BLE peripherals, and 40+ 2.4GHz wireless USB receivers. Zero Input Monitoring TCC prompts and zero outbound network symbols.",
      "hero.brewTitle": "Install via Homebrew Cask",
      "hero.copyBtn": "Copy",
      "hero.ctaReleases": "Download on GitHub Releases",
      "hero.ctaSource": "Explore Rust + Swift 6 Source",
      "metrics.drivers": "2.4GHz Vendor HID Driver Families",
      "metrics.tcc": "TCC Prompts & Network Symbols",
      "metrics.ram": "Native SwiftUI Memory Footprint",
      "sim.tryHint": "Click any card or ring to inspect 72h curves · Click pin to update menu bar:",
      "sim.mode8": "8-Device Spotlight Deck",
      "sim.mode3": "3-Device Compact Stack",
      "popover.title": "Batteries",
      "popover.settings": "⚙ Settings…",
      "popover.hint": "Click card for Liquid Glass drawer",
      "popover.quit": "Quit",
      "widgets.tag": "WidgetKit & Sidebar Settings",
      "widgets.title": "3-size desktop widgets and sidebar preferences in Liquid Glass.",
      "widgets.desc":
        "Shared semantic tokens and read-only 72h discharge ring buffers power the menu bar popover, sidebar preferences, and Small / Medium / Large desktop widgets with macOS Vibrant wallpaper fusion.",
      "widgets.smallMeta": "1-device Hero Spotlight & 2×2 labeled ring matrix",
      "widgets.mediumMeta": "2×2 dual-column 4-device Bento grid (≤138pt zero clipping)",
      "widgets.headerTitle": "Batteries",
      "settings.pill": "Sidebar Preferences & 2.4G Scanner",
      "settings.meta": "Translucent sidebar + live menu bar preview + 30s unknown 2.4GHz differential scanner",
      "settings.nav1": "General",
      "settings.nav2": "Menu Bar & Alerts",
      "settings.nav3": "Collectors & 2.4G",
      "settings.nav4": "Privacy & Legal",
      "settings.scanTitle": "Nearby Unrecognized 2.4G Receivers (0xFF00–0xFFFF)",
      "settings.scanSub":
        "Captures vendor HID battery bytes during a 30s power-toggle window with collapsed raw hex frames and atomic custom-profiles.v1.json binding.",
      "settings.zeroTcc": "Zero Input Monitoring TCC",
      "drivers.tag": "Hardware Compatibility",
      "drivers.title": "Apple ecosystem, dual-mode BLE, and 37+ 2.4GHz vendor protocols.",
      "drivers.searchPlaceholder": "Search brand or protocol (e.g. VGN, Logitech, Razer, AULA, AirPods)…",
      "arch.tag": "Zero-Compromise Engineering",
      "arch.title": "Three privacy & security invariants enforced at compile time.",
      "arch.p1Title": "Zero Input Monitoring TCC",
      "arch.p1Desc":
        "The Rust HID engine filters UsagePage >= 0xFF00 vendor pages exclusively with shared handles, never opening 0x0001 / 0x000C keyboard or mouse input pages.",
      "arch.p2Title": "Zero Network Symbols",
      "arch.p2Desc":
        "Every Release slice is audited with nm -u to guarantee zero URLSession, CFNetwork, or nw_connection symbols alongside zero HTTP crates.",
      "arch.p3Title": "Dual-Process & Honest Cache",
      "arch.p3Desc":
        "Automatic wired+2.4G single-card cable folding, cold-start light-sleep red-alert immunity, 180s Watch charge expiry, and read-only vendor daemon conflict diagnostics.",
      "toast.copied": "Copied Homebrew install command",
    },
  };

  const DEVICES = [
    {
      id: "vgn-mouse",
      zhName: "VGN 蜻蜓 F1 PRO MAX",
      enName: "VGN Dragonfly F1 PRO MAX",
      shortZh: "VGN 鼠标",
      shortEn: "VGN Mouse",
      glyph: "🖱",
      bus: "2.4G",
      group: ["all", "24g", "input"],
      pct: 95,
      voltageMv: 4201,
      state: "online",
      zhSub: "在线 · 4201 mV",
      enSub: "Active · 4201 mV",
      driver: "hub_core::compx",
      rateZh: "约 3 天 4 小时 · -1.2%/小时",
      rateEn: "~3d 4h left · -1.2%/h",
      curve: [99, 98, 97, 97, 96, 95, 95],
      inCompact: true,
    },
    {
      id: "edifier-headset",
      zhName: "EDIFIER W820NB 双金标版",
      enName: "EDIFIER W820NB Plus",
      shortZh: "W820NB",
      shortEn: "W820NB",
      glyph: "🎧",
      bus: "BT",
      group: ["all", "audio"],
      pct: 90,
      voltageMv: null,
      state: "online",
      zhSub: "在线 · 刚刚",
      enSub: "Active · Just now",
      driver: "macos::IOPowerSourcesAccessory",
      rateZh: "约 2 天 10 小时 · -1.5%/小时",
      rateEn: "~2d 10h left · -1.5%/h",
      curve: [96, 95, 94, 92, 91, 90, 90],
      inCompact: true,
    },
    {
      id: "aula-kbd",
      zhName: "AULA-S99-5.2-1 机械键盘",
      enName: "AULA-S99-5.2-1 Keyboard",
      shortZh: "AULA S99",
      shortEn: "AULA S99",
      glyph: "⌨️",
      bus: "BLE",
      group: ["all", "input"],
      pct: 86,
      voltageMv: null,
      state: "online",
      zhSub: "在线 · 12秒前",
      enSub: "Active · 12s ago",
      driver: "macos::IOPowerSourcesAccessory",
      rateZh: "约 4 天 · -0.9%/小时",
      rateEn: "~4d left · -0.9%/h",
      curve: [91, 90, 89, 88, 87, 86, 86],
      inCompact: true,
    },
    {
      id: "airpods-pro",
      zhName: "AirPods Pro (USB-C)",
      enName: "AirPods Pro (USB-C)",
      shortZh: "AirPods Pro",
      shortEn: "AirPods Pro",
      glyph: "🎵",
      bus: "BLE",
      group: ["all", "audio", "apple"],
      pct: 89,
      voltageMv: null,
      state: "online",
      parts: { left: 92, right: 89, casePct: 76 },
      zhSub: "L 92% · R 89% · 盒 76%",
      enSub: "L 92% · R 89% · Case 76%",
      driver: "macos::ContinuityBLE",
      rateZh: "约 5 小时 20 分 · -16.5%/小时",
      rateEn: "~5h 20m left · -16.5%/h",
      curve: [98, 96, 94, 92, 91, 90, 89],
      inCompact: false,
    },
    {
      id: "iphone-wifi",
      zhName: "iPhone 16 Pro",
      enName: "iPhone 16 Pro",
      shortZh: "iPhone",
      shortEn: "iPhone",
      glyph: "📱",
      bus: "Wi-Fi",
      group: ["all", "apple"],
      pct: 94,
      voltageMv: 4290,
      state: "charging",
      zhSub: "充电中 · 4290 mV",
      enSub: "Charging · 4290 mV",
      driver: "idevice::diagnostics_relay",
      rateZh: "USB-C 快充中",
      rateEn: "Fast charging via USB-C",
      curve: [82, 84, 87, 89, 91, 93, 94],
      inCompact: false,
    },
    {
      id: "apple-watch",
      zhName: "Apple Watch",
      enName: "Apple Watch",
      shortZh: "Watch",
      shortEn: "Watch",
      glyph: "⌚️",
      bus: "Wi-Fi",
      group: ["all", "apple", "low"],
      pct: 18,
      voltageMv: null,
      state: "low",
      zhSub: "低电量 · 约 4 小时",
      enSub: "Low Battery · ~4h left",
      driver: "idevice::companion_proxy",
      rateZh: "约 4 小时 10 分 · -4.3%/小时",
      rateEn: "~4h 10m left · -4.3%/h",
      curve: [32, 29, 26, 24, 21, 19, 18],
      inCompact: false,
    },
    {
      id: "macbook-pro",
      zhName: "MacBook Pro 14\"",
      enName: "MacBook Pro 14\"",
      shortZh: "MacBook",
      shortEn: "MacBook",
      glyph: "💻",
      bus: "Built-In",
      group: ["all", "apple"],
      pct: 88,
      voltageMv: 12180,
      state: "charging",
      macDiag: { health: "96.4%", cycles: 68, mah: "6018/6240 mAh", watts: "70W" },
      zhSub: "健康 96.4% · 循环 68 · 70W",
      enSub: "Health 96.4% · 68 cycles · 70W",
      driver: "macos::AppleSmartBattery",
      rateZh: "70W 适配器供电中",
      rateEn: "70W AC Power Connected",
      curve: [78, 80, 82, 84, 86, 87, 88],
      inCompact: false,
    },
    {
      id: "dualsense",
      zhName: "DualSense 无线手柄",
      enName: "DualSense Controller",
      shortZh: "DualSense",
      shortEn: "DualSense",
      glyph: "🎮",
      bus: "BT",
      group: ["all", "input", "low"],
      pct: 9,
      voltageMv: null,
      state: "critical",
      zhSub: "电量严重不足 · 55秒前",
      enSub: "Critical Battery · 55s ago",
      driver: "macos::SPBluetoothDataType",
      rateZh: "约 45 分钟 · -12.0%/小时",
      rateEn: "~45m left · -12.0%/h",
      curve: [28, 24, 20, 17, 14, 11, 9],
      inCompact: false,
    },
  ];

  const DRIVERS = [
    {
      brand: "Logitech Lightspeed / Bolt",
      protocol: "HID++ 2.0 (0xFF00 / 0xFF43)",
      zh: "GPW / PRO X SUPERLIGHT 1 & 2、G502 X、G915、MX Master / Keys Bolt 接收器与有线单卡合并",
      en: "GPW / PRO X SUPERLIGHT 1 & 2, G502 X, G915, MX Bolt receivers & wired cable merge",
    },
    {
      brand: "Compx / VGN / VXE / Kysona",
      protocol: "Vendor 0xFF02 + Wired Fold",
      zh: "VGN 蜻蜓 F1 PRO MAX / R1、VXE 狂龙、Kysona M600，支持插线充电单卡折叠与毫伏电压回写",
      en: "VGN Dragonfly F1 PRO MAX / R1, VXE, Kysona M600 with wired-charging fold & mV sync",
    },
    {
      brand: "Razer HyperSpeed",
      protocol: "Vendor 0xFF00 Transaction",
      zh: "Viper V2/V3 Pro、DeathAdder V3 Pro、Basilisk V3 Pro、BlackWidow 2.4G 无线接收器",
      en: "Viper V2/V3 Pro, DeathAdder V3 Pro, Basilisk V3 Pro, BlackWidow HyperSpeed dongles",
    },
    {
      brand: "Apple iPhone / iPad / Watch",
      protocol: "idevice Wi-Fi & Companion",
      zh: "局域网无感轮询已信任 iPhone / iPad 电量与电压，配对 Apple Watch 支持 180s 充电过期保护",
      en: "Wi-Fi lockdown diagnostics_relay for iPhone/iPad & companion_proxy for paired Apple Watch",
    },
    {
      brand: "AirPods / Beats / Magic / Pencil",
      protocol: "L0 Powerd + L1 0x004C BLE",
      zh: "AirPods Pro 左/右/盒分项胶囊、妙控键鼠板、Apple Pencil 手写笔精准图标与零权限蓝牙电源",
      en: "Split L/R/Case bars for AirPods Pro, Beats, Magic peripherals & Apple Pencil taxonomy",
    },
    {
      brand: "AULA 狼蛛 / 第三方双模蓝牙键鼠",
      protocol: "IOPSCopyPowerSourcesByType(4)",
      zh: "AULA S99、EDIFIER 漫步者、Keychron 等 BLE/Classic 蓝牙外设零权限秒级通知采集与复合键盘纠偏",
      en: "Zero-TCC macOS powerd accessory power sources with composite NKRO keyboard category fix",
    },
    {
      brand: "ATK / Beken / MCHOSE 迈从",
      protocol: "Vendor 0xFF01 / 0xFF00",
      zh: "ATK 烈空 F1 / X1、迈从 A5 / G3 / K99 等国产高刷 4K/8K 2.4GHz 无线接收器家族",
      en: "ATK Blazing Sky F1 / X1, MCHOSE A5 / G3 / K99 4K/8K wireless 2.4GHz receivers",
    },
    {
      brand: "Keychron Link / ROG / Corsair",
      protocol: "Vendor 0xFF00..0xFFFF",
      zh: "Keychron 2.4G Link、ASUS ROG Omni、Corsair Slipstream、Glorious、Akko、Sony INZONE 等 37 家族",
      en: "Keychron Link, ASUS ROG Omni, Corsair Slipstream, Glorious, Akko, Sony INZONE & 37+ families",
    },
  ];

  const FILTERS = [
    { id: "all", zh: "全部", en: "All" },
    { id: "24g", zh: "2.4G", en: "2.4G" },
    { id: "apple", zh: "Apple", en: "Apple" },
    { id: "input", zh: "键鼠外设", en: "Peripherals" },
    { id: "audio", zh: "音频", en: "Audio" },
    { id: "low", zh: "低电量", en: "Low" },
  ];

  let state = {
    lang: "zh",
    theme: "dark",
    density: "full", // 'full' (8 devices) | 'compact' (3 devices)
    filter: "all",
    expandedIds: new Set(["vgn-mouse"]),
    pinnedIds: ["vgn-mouse"],
    searchQuery: "",
  };

  function colorForDevice(dev) {
    if (dev.state === "critical" || dev.pct <= 10) return "var(--semantic-red)";
    if (dev.state === "low" || dev.pct <= 20) return "var(--semantic-orange)";
    return "var(--semantic-green)";
  }

  function makeRingSVG(dev, size = 36, stroke = 3.4) {
    const r = (size - stroke) / 2;
    const c = 2 * Math.PI * r;
    const offset = c * (1 - Math.min(100, Math.max(0, dev.pct)) / 100);
    const color = colorForDevice(dev);
    const badge =
      dev.state === "charging"
        ? `<circle cx="${size - 5.5}" cy="${size - 5.5}" r="5.5" fill="var(--bg-base)"/><text x="${size - 5.5}" y="${size - 2.5}" text-anchor="middle" font-size="7.5" fill="${color}">⚡</text>`
        : "";
    return `
      <svg width="${size}" height="${size}" viewBox="0 0 ${size} ${size}" aria-hidden="true">
        <circle cx="${size / 2}" cy="${size / 2}" r="${r}" fill="none" stroke="var(--track-stroke)" stroke-width="${stroke}" />
        <circle cx="${size / 2}" cy="${size / 2}" r="${r}" fill="none" stroke="${color}" stroke-width="${stroke}"
          stroke-linecap="round" stroke-dasharray="${c.toFixed(1)}" stroke-dashoffset="${offset.toFixed(1)}"
          transform="rotate(-90 ${size / 2} ${size / 2})" />
        <text x="${size / 2}" y="${size / 2 + size * 0.13}" text-anchor="middle" font-size="${(size * 0.36).toFixed(1)}">${dev.glyph}</text>
        ${badge}
      </svg>
    `;
  }

  function makeSparklineSVG(points, color) {
    const w = 280;
    const h = 26;
    const pad = 3;
    const step = (w - pad * 2) / Math.max(1, points.length - 1);
    const coords = points.map((p, idx) => {
      const x = pad + idx * step;
      const y = pad + (1 - p / 100) * (h - pad * 2);
      return [x, y];
    });
    const lineD = coords.map((pt, i) => `${i === 0 ? "M" : "L"}${pt[0].toFixed(1)},${pt[1].toFixed(1)}`).join(" ");
    const last = coords[coords.length - 1];
    const areaD = `${lineD} L${last[0].toFixed(1)},${h - pad} L${coords[0][0].toFixed(1)},${h - pad} Z`;
    return `
      <svg width="100%" height="${h}" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none" aria-hidden="true">
        <line x1="${pad}" y1="${h / 2}" x2="${w - pad}" y2="${h / 2}" stroke="var(--track-stroke)" stroke-dasharray="2 2" stroke-width="0.7" />
        <path d="${areaD}" fill="${color}" fill-opacity="0.16" />
        <path d="${lineD}" fill="none" stroke="${color}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" />
        <circle cx="${last[0].toFixed(1)}" cy="${last[1].toFixed(1)}" r="3" fill="${color}" />
      </svg>
    `;
  }

  function activePool() {
    const base = state.density === "compact" ? DEVICES.filter((d) => d.inCompact) : DEVICES.slice();
    return base.sort((a, b) => {
      const ap = state.pinnedIds.indexOf(a.id);
      const bp = state.pinnedIds.indexOf(b.id);
      if (ap !== -1 && bp !== -1) return ap - bp;
      if (ap !== -1) return -1;
      if (bp !== -1) return 1;
      return 0;
    });
  }

  function renderSimulator() {
    const pool = activePool();
    const isZh = state.lang === "zh";

    // Menu bar status item
    const menubarEl = document.getElementById("simMenubarPinned");
    const pinnedDevs = state.pinnedIds.map((id) => pool.find((d) => d.id === id)).filter(Boolean);
    if (pinnedDevs.length > 0) {
      menubarEl.innerHTML = pinnedDevs
        .map((d) => `<span>${d.glyph} ${d.pct}%</span>`)
        .join(`<span style="opacity:0.4">·</span>`);
    } else {
      menubarEl.innerHTML = `<span>🔋 100%</span>`;
    }

    // Header pills & subtitle
    const lowCount = pool.filter((d) => d.pct <= 20 && d.state !== "charging").length;
    const alertPill = document.getElementById("simHeaderAlertPill");
    alertPill.textContent = lowCount > 0 ? (isZh ? `${lowCount} 低电` : `${lowCount} Low`) : "";

    const pinPill = document.getElementById("simHeaderPinPill");
    pinPill.textContent =
      pinnedDevs.length > 0 ? (isZh ? `置顶 ${pinnedDevs.length}` : `Pin ${pinnedDevs.length}`) : "";

    document.getElementById("simSubtitle").textContent = isZh
      ? `Mac mini M4 · ${pool.length} 台外设`
      : `Mac mini M4 · ${pool.length} Devices`;

    // Overview Deck (shown only when >= 4 devices)
    const deckEl = document.getElementById("simOverviewDeck");
    if (pool.length < 4) {
      deckEl.classList.add("hidden");
      state.filter = "all";
    } else {
      deckEl.classList.remove("hidden");
      const ringsEl = document.getElementById("simSpotlightRings");
      ringsEl.innerHTML = pool
        .slice(0, 4)
        .map((dev) => {
          const selected = state.expandedIds.has(dev.id) ? "selected" : "";
          const shortLabel = isZh ? dev.shortZh : dev.shortEn;
          return `
            <button type="button" class="ring-spot-btn ${selected}" data-toggle-id="${dev.id}">
              ${makeRingSVG(dev, 39, 3.6)}
              <span class="ring-pct">${dev.pct}%</span>
              <span class="ring-short-name">${shortLabel}</span>
            </button>
          `;
        })
        .join("");

      const filterRail = document.getElementById("simFilterRail");
      filterRail.innerHTML = FILTERS.map((f) => {
        const count = pool.filter((d) => d.group.includes(f.id)).length;
        if (count === 0 && f.id !== "all") return "";
        const active = state.filter === f.id ? "active" : "";
        const lowClass = f.id === "low" ? "low-pill" : "";
        return `
          <button type="button" class="seg-pill ${active} ${lowClass}" data-filter="${f.id}">
            <span>${isZh ? f.zh : f.en}</span>
            <span class="seg-count">${count}</span>
          </button>
        `;
      }).join("");
    }

    // Filtered device cards
    const visible = pool.filter((d) => d.group.includes(state.filter));
    const listEl = document.getElementById("simCardsList");
    listEl.innerHTML = visible
      .map((dev) => {
        const isExpanded = state.expandedIds.has(dev.id);
        const isPinned = state.pinnedIds.includes(dev.id);
        const color = colorForDevice(dev);
        const pctClass = dev.pct <= 10 ? "crit" : dev.pct <= 20 ? "warn" : "";
        const name = isZh ? dev.zhName : dev.enName;
        const sub = isZh ? dev.zhSub : dev.enSub;

        let extraDrawer = "";
        if (dev.parts) {
          const items = [
            [isZh ? "左耳" : "Left", dev.parts.left],
            [isZh ? "右耳" : "Right", dev.parts.right],
            [isZh ? "充电盒" : "Case", dev.parts.casePct],
          ];
          extraDrawer = `<div class="earbuds-grid">${items
            .map(
              ([lbl, val]) => `
              <div>
                <div class="earbud-col-head"><span>${lbl}</span><strong>${val}%</strong></div>
                <div class="liquid-capsule-track"><div class="liquid-capsule-fill" style="width:${val}%;background:var(--semantic-green)"></div></div>
              </div>`
            )
            .join("")}</div>`;
        } else if (dev.macDiag) {
          extraDrawer = `
            <div class="drawer-pills-row">
              <span class="micro-pill pill-green">♥ ${isZh ? "健康" : "Health"} ${dev.macDiag.health}</span>
              <span class="micro-pill pill-accent">↻ ${dev.macDiag.cycles} ${isZh ? "次循环" : "Cycles"}</span>
              <span class="micro-pill pill-accent">${dev.macDiag.mah}</span>
            </div>`;
        }

        const drawerHTML = isExpanded
          ? `
          <div class="card-drawer">
            <div class="drawer-meta-row">
              <span>${dev.voltageMv ? `${dev.voltageMv} mV · ` : ""}${isZh ? dev.rateZh : dev.rateEn}</span>
              <span>${dev.pct}%</span>
            </div>
            <div class="liquid-capsule-track">
              <div class="liquid-capsule-fill" style="width:${dev.pct}%;background:${color}"></div>
            </div>
            ${extraDrawer}
            <div class="sparkline-box">
              ${makeSparklineSVG(dev.curve, color)}
            </div>
            <div class="driver-foot">
              <span>${dev.driver}</span>
              <span>UsagePage ≥ 0xFF00 / Zero-TCC</span>
            </div>
          </div>`
          : "";

        return `
          <div class="sim-device-card ${isExpanded ? "expanded" : ""}">
            <div class="card-main-row" data-toggle-id="${dev.id}">
              ${makeRingSVG(dev, 33, 3.2)}
              <div class="card-info">
                <div class="card-title-line">
                  <span class="card-name">${name}</span>
                  <span class="bus-tag">${dev.bus}</span>
                </div>
                <div class="card-subtitle ${dev.state === "charging" ? "charging" : ""}">${sub}</div>
              </div>
              <div class="card-trailing">
                <button type="button" class="pin-btn ${isPinned ? "pinned" : ""}" data-pin-id="${dev.id}" title="Pin to Menu Bar" aria-label="Pin">📌</button>
                <span class="card-pct ${pctClass}">${dev.pct}%</span>
              </div>
            </div>
            ${drawerHTML}
          </div>
        `;
      })
      .join("");
  }

  function renderWidgetsPreview() {
    const isZh = state.lang === "zh";
    const top4 = DEVICES.slice(0, 4);

    document.getElementById("widgetSmallGrid").innerHTML = top4
      .map(
        (dev) => `
        <div class="small-slot">
          ${makeRingSVG(dev, 38, 3.5)}
          <span class="ring-pct">${dev.pct}%</span>
          <span class="ring-short-name">${isZh ? dev.shortZh : dev.shortEn}</span>
        </div>`
      )
      .join("");

    document.getElementById("widgetMediumBento").innerHTML = top4
      .map(
        (dev) => `
        <div class="bento-tile">
          ${makeRingSVG(dev, 28, 2.8)}
          <div class="card-info">
            <div class="card-name" style="font-size:11px">${isZh ? dev.shortZh : dev.shortEn}</div>
            <div class="card-subtitle" style="font-size:9px">${dev.bus} · ${isZh ? "在线" : "Active"}</div>
          </div>
          <strong style="font-size:12px">${dev.pct}%</strong>
        </div>`
      )
      .join("");
  }

  function renderDrivers() {
    const isZh = state.lang === "zh";
    const q = state.searchQuery.trim().toLowerCase();
    const matched = DRIVERS.filter(
      (d) =>
        !q ||
        d.brand.toLowerCase().includes(q) ||
        d.protocol.toLowerCase().includes(q) ||
        d.zh.toLowerCase().includes(q) ||
        d.en.toLowerCase().includes(q)
    );
    document.getElementById("driverGrid").innerHTML = matched
      .map(
        (d) => `
        <article class="driver-card glass-surface">
          <div class="driver-card-top">
            <span class="driver-brand">${d.brand}</span>
            <span class="driver-protocol">${d.protocol}</span>
          </div>
          <div class="driver-models">${isZh ? d.zh : d.en}</div>
        </article>`
      )
      .join("");
  }

  function applyTranslations() {
    const dict = I18N[state.lang];
    document.documentElement.lang = state.lang === "zh" ? "zh-Hans" : "en";
    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const key = el.getAttribute("data-i18n");
      if (dict[key]) el.textContent = dict[key];
    });
    const searchInput = document.getElementById("driverSearchInput");
    if (searchInput) searchInput.placeholder = dict["drivers.searchPlaceholder"];
    document.getElementById("langToggle").textContent = state.lang === "zh" ? "EN" : "中文";
    renderSimulator();
    renderWidgetsPreview();
    renderDrivers();
  }

  function showToast(msg) {
    const toast = document.getElementById("copyToast");
    toast.textContent = msg;
    toast.classList.add("visible");
    window.clearTimeout(showToast._timer);
    showToast._timer = window.setTimeout(() => toast.classList.remove("visible"), 2000);
  }

  document.addEventListener("DOMContentLoaded", () => {
    // Language toggle
    document.getElementById("langToggle").addEventListener("click", () => {
      state.lang = state.lang === "zh" ? "en" : "zh";
      applyTranslations();
    });

    // Theme toggle
    document.getElementById("themeToggle").addEventListener("click", (e) => {
      state.theme = state.theme === "dark" ? "light" : "dark";
      document.documentElement.setAttribute("data-theme", state.theme);
      e.currentTarget.textContent = state.theme === "dark" ? "☀︎" : "☾";
    });

    // Copy Homebrew command
    document.getElementById("copyBrewBtn").addEventListener("click", async () => {
      const text = document.getElementById("brewCommand").textContent;
      try {
        await navigator.clipboard.writeText(text);
      } catch (_) {
        /* fallback ignored */
      }
      showToast(I18N[state.lang]["toast.copied"]);
    });

    // Density mode switch (8 devices vs 3 devices)
    document.querySelectorAll(".density-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".density-btn").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.density = btn.getAttribute("data-density");
        renderSimulator();
      });
    });

    // Refresh spin feedback
    document.getElementById("simRefreshBtn").addEventListener("click", (e) => {
      const btn = e.currentTarget;
      btn.classList.add("spinning");
      window.setTimeout(() => btn.classList.remove("spinning"), 380);
    });

    // Event delegation for simulator cards, spotlight rings, filters, and pin buttons
    document.querySelector(".popover-frame").addEventListener("click", (e) => {
      const pinBtn = e.target.closest("[data-pin-id]");
      if (pinBtn) {
        e.stopPropagation();
        const id = pinBtn.getAttribute("data-pin-id");
        const idx = state.pinnedIds.indexOf(id);
        if (idx !== -1) {
          state.pinnedIds.splice(idx, 1);
        } else {
          if (state.pinnedIds.length >= 2) state.pinnedIds.shift();
          state.pinnedIds.push(id);
        }
        renderSimulator();
        return;
      }

      const filterBtn = e.target.closest("[data-filter]");
      if (filterBtn) {
        state.filter = filterBtn.getAttribute("data-filter");
        renderSimulator();
        return;
      }

      const toggleEl = e.target.closest("[data-toggle-id]");
      if (toggleEl) {
        const id = toggleEl.getAttribute("data-toggle-id");
        if (state.expandedIds.has(id)) {
          state.expandedIds.delete(id);
        } else {
          state.expandedIds.add(id);
        }
        renderSimulator();
      }
    });

    // Driver search
    document.getElementById("driverSearchInput").addEventListener("input", (e) => {
      state.searchQuery = e.target.value;
      renderDrivers();
    });

    applyTranslations();
  });
})();
