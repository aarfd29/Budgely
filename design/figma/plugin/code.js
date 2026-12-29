// Budgely — Native Figma Auto-Layout Generator Plugin
// Generates 3 visual candidate rows x 6 iPhone 16 Pro (393x852) screens = 18 editable Auto-Layout frames
// plus a "Budgely Semantic Tokens" Figma Variable collection (safely handles Free plan mode limits).

function hexToRgb(hex) {
  const clean = hex.replace('#', '');
  const num = parseInt(clean, 16);
  return {
    r: ((num >> 16) & 255) / 255,
    g: ((num >> 8) & 255) / 255,
    b: (num & 255) / 255,
  };
}

function solid(hex, opacity = 1) {
  return [{ type: 'SOLID', color: hexToRgb(hex), opacity }];
}

const CANDIDATES = [
  {
    key: 'A',
    name: 'Candidate A — Clean Apple HIG Clay',
    bg: '#F2F2F7',
    card: '#FFFFFF',
    border: '#E5E7EB',
    text: '#111827',
    muted: '#6B7280',
    accent: '#4F46E5',
    income: '#16A34A',
    caution: '#D97706',
    expense: '#DC2626',
    transfer: '#0284C7',
    budiNote: 'budi_*.usdz (Mint Clay, ≤ 1.5 MB)',
    rowBg: '#E5E7EB',
  },
  {
    key: 'B',
    name: 'Candidate B — Vibrant Bento Glass',
    bg: '#0F172A',
    card: '#1E293B',
    border: '#334155',
    text: '#F8FAFC',
    muted: '#CBD5E1',
    accent: '#06B6D4',
    income: '#10B981',
    caution: '#F59E0B',
    expense: '#F43F5E',
    transfer: '#818CF8',
    budiNote: 'budi_*.usdz (Glossy Glass-Clay + Coin)',
    rowBg: '#172554',
  },
  {
    key: 'C',
    name: 'Candidate C — Executive Dark Wealth',
    bg: '#000000',
    card: '#1C1C1E',
    border: '#2C2C2E',
    text: '#FFFFFF',
    muted: '#9CA3AF',
    accent: '#F59E0B',
    income: '#22C55E',
    caution: '#F59E0B',
    expense: '#EF4444',
    transfer: '#38BDF8',
    budiNote: 'budi_*.usdz (Metallic-Clay + Vault Shield)',
    rowBg: '#0A0A0C',
  },
];

function makeText(content, size, weight, colorHex, fillWidth = false) {
  const node = figma.createText();
  node.fontName = { family: 'Inter', style: weight };
  node.fontSize = size;
  node.characters = content;
  node.fills = solid(colorHex);
  if (fillWidth) {
    node.textAutoResize = 'HEIGHT';
  }
  return node;
}

function makeAutoFrame(name, direction, spacing, padX, padY, bgHex, radius = 0, borderHex = null) {
  const f = figma.createFrame();
  f.name = name;
  f.layoutMode = direction;
  f.itemSpacing = spacing;
  f.paddingLeft = padX;
  f.paddingRight = padX;
  f.paddingTop = padY;
  f.paddingBottom = padY;
  f.primaryAxisSizingMode = 'AUTO';
  f.counterAxisSizingMode = 'AUTO';
  f.cornerRadius = radius;
  if (bgHex) f.fills = solid(bgHex);
  else f.fills = [];
  if (borderHex) {
    f.strokes = solid(borderHex);
    f.strokeWeight = 1;
  }
  return f;
}

function addCard(parent, title, subtitle, valueText, valueColor, theme) {
  const card = makeAutoFrame(`Card / ${title}`, 'VERTICAL', 6, 16, 14, theme.card, 18, theme.border);
  parent.appendChild(card);
  card.layoutSizingHorizontal = 'FILL';

  const row = makeAutoFrame('Row', 'HORIZONTAL', 8, 0, 0, null);
  card.appendChild(row);
  row.layoutSizingHorizontal = 'FILL';
  row.primaryAxisAlignItems = 'SPACE_BETWEEN';
  row.counterAxisAlignItems = 'CENTER';

  const t = makeText(title, 14, 'Semi Bold', theme.text);
  row.appendChild(t);
  if (valueText) {
    const v = makeText(valueText, 13, 'Bold', valueColor || theme.text);
    row.appendChild(v);
  }
  if (subtitle) {
    const s = makeText(subtitle, 12, 'Regular', theme.muted, true);
    card.appendChild(s);
    s.layoutSizingHorizontal = 'FILL';
  }
  return card;
}

function addProgressBar(parent, ratio, fillHex, trackHex) {
  const track = figma.createFrame();
  track.name = 'Progress Track';
  track.resize(321, 10);
  track.cornerRadius = 5;
  track.fills = solid(trackHex);
  track.layoutMode = 'NONE';
  const fill = figma.createRectangle();
  fill.name = 'Progress Fill';
  fill.resize(Math.max(12, Math.round(321 * Math.min(1, ratio))), 10);
  fill.cornerRadius = 5;
  fill.fills = solid(fillHex);
  track.appendChild(fill);
  parent.appendChild(track);
  track.layoutSizingHorizontal = 'FILL';
}

function addTabBar(screen, activeTab, theme) {
  const bar = makeAutoFrame('iOS Tab Bar', 'HORIZONTAL', 4, 10, 10, theme.card, 0, theme.border);
  screen.appendChild(bar);
  bar.layoutSizingHorizontal = 'FILL';
  bar.primaryAxisAlignItems = 'SPACE_BETWEEN';
  bar.counterAxisAlignItems = 'CENTER';

  const labels = ['Home', 'Mutasi', '+', 'Analitik', 'Budget'];
  labels.forEach((lbl) => {
    if (lbl === '+') {
      const fab = makeAutoFrame('Center Quick Add (+)', 'HORIZONTAL', 0, 16, 12, theme.accent, 999);
      fab.appendChild(makeText('+', 18, 'Bold', '#FFFFFF'));
      bar.appendChild(fab);
    } else {
      const isAct = lbl === activeTab;
      const item = makeText(lbl, 12, isAct ? 'Bold' : 'Medium', isAct ? theme.accent : theme.muted);
      bar.appendChild(item);
    }
  });
}

function createScreenFrame(title, theme, includeTabBarActive) {
  const screen = figma.createFrame();
  screen.name = title;
  screen.resize(393, 852);
  screen.cornerRadius = 40;
  screen.fills = solid(theme.bg);
  screen.strokes = solid(theme.border);
  screen.strokeWeight = 1.5;
  screen.clipsContent = true;

  screen.layoutMode = 'VERTICAL';
  screen.primaryAxisSizingMode = 'FIXED';
  screen.counterAxisSizingMode = 'FIXED';
  screen.itemSpacing = 12;
  screen.paddingLeft = 18;
  screen.paddingRight = 18;
  screen.paddingTop = 18;
  screen.paddingBottom = 16;

  // Status bar
  const status = makeAutoFrame('Status Bar', 'HORIZONTAL', 8, 8, 4, null);
  status.primaryAxisAlignItems = 'SPACE_BETWEEN';
  status.counterAxisAlignItems = 'CENTER';
  status.appendChild(makeText('09:41', 13, 'Semi Bold', theme.text));
  const island = figma.createRectangle();
  island.name = 'Dynamic Island';
  island.resize(104, 24);
  island.cornerRadius = 12;
  island.fills = solid('#000000');
  status.appendChild(island);
  status.appendChild(makeText('5G 100%', 12, 'Medium', theme.text));
  screen.appendChild(status);
  status.layoutSizingHorizontal = 'FILL';

  // Content slot
  const content = makeAutoFrame('Content', 'VERTICAL', 12, 0, 0, null);
  screen.appendChild(content);
  content.layoutSizingHorizontal = 'FILL';
  content.layoutGrow = 1;

  if (includeTabBarActive) {
    addTabBar(screen, includeTabBarActive, theme);
  }
  return { screen, content };
}

function buildSixScreensForCandidate(theme) {
  const row = makeAutoFrame(theme.name, 'HORIZONTAL', 28, 28, 28, theme.rowBg, 28);
  row.counterAxisAlignItems = 'MIN';

  const heading = makeAutoFrame('Row Label', 'VERTICAL', 6, 0, 12, null);
  heading.appendChild(makeText(theme.name, 22, 'Bold', theme.text));
  heading.appendChild(makeText(theme.budiNote, 13, 'Medium', theme.muted));
  heading.appendChild(makeText('6 Surfaces · 393×852\nApple HIG · SF Rounded\nDouble-Entry Safe', 12, 'Regular', theme.muted));
  heading.resize(260, 120);
  row.appendChild(heading);

  // 1. Root / Gate — Onboarding & Biometric Lock
  {
    const { screen, content } = createScreenFrame(`${theme.key}1 — Root: Onboarding & Biometric Lock`, theme, null);
    content.appendChild(makeText('Budgely Vault', 26, 'Bold', theme.text));
    addCard(content, '3D Mascot Slot — Budi', `${theme.budiNote} (state: budi_vault_guard / budi_wave)`, 'USDZ', theme.accent, theme);
    addCard(content, 'Keamanan Aktif', 'Keychain kSecAttrAccessibleWhenUnlockedThisDeviceOnly • NSFileProtectionComplete • Privacy Blur saat scenePhase != .active', 'OK', theme.income, theme);
    addCard(content, 'Langkah Onboarding (3)', '1. Mata Uang IDR (id-ID)\n2. Saldo Pembuka Kas/BCA/GoPay\n3. FaceID & Apple Shortcuts', '1–3', theme.text, theme);
    const cta = makeAutoFrame('CTA — Buka dengan Face ID', 'HORIZONTAL', 8, 16, 14, theme.accent, 16);
    cta.primaryAxisAlignItems = 'CENTER';
    cta.appendChild(makeText('Buka dengan Face ID', 15, 'Bold', '#FFFFFF'));
    content.appendChild(cta);
    cta.layoutSizingHorizontal = 'FILL';
    row.appendChild(screen);
  }

  // 2. Tab 1 — Dashboard
  {
    const { screen, content } = createScreenFrame(`${theme.key}2 — Tab 1: Dashboard`, theme, 'Home');
    content.appendChild(makeText('Dashboard', 26, 'Bold', theme.text));
    addCard(content, 'Total Kekayaan Bersih', 'Number Ticker (.numericText + .monospacedDigit) • ↑10,5jt ↓4,5jt', 'Rp 28.650.000', theme.accent, theme);
    addCard(content, '3D Budi Mood Badge', 'budi_thriving / neutral / cautious (maks 1 live viewport)', 'Thriving', theme.income, theme);
    addCard(content, 'BCA Utama (••4821)', 'Aset Bank • Transfer = Mutasi Aset', 'Rp 14.500.000', theme.text, theme);
    addCard(content, 'GoPay (E-Wallet)', 'Aset E-Wallet • Ikon 3D clay ringan', 'Rp 850.000', theme.text, theme);
    const sav = addCard(content, 'Dana Darurat', 'Rp 21.000.000 / Rp 30.000.000', '70%', theme.income, theme);
    addProgressBar(sav, 0.7, theme.income, theme.border);
    addCard(content, 'Kopi Susu Gula Aren', 'GoPay • 08:15 • Expense:Food', '-Rp 35.000', theme.expense, theme);
    row.appendChild(screen);
  }

  // 3. Tab 2 — Transactions & Staging Queue
  {
    const { screen, content } = createScreenFrame(`${theme.key}3 — Tab 2: Transactions`, theme, 'Mutasi');
    content.appendChild(makeText('Transaksi', 26, 'Bold', theme.text));
    addCard(content, 'Search (.searchable)', 'Filter: Semua | Keluar | Masuk | Transfer | Staging', null, null, theme);
    addCard(content, 'Staging Queue — Shortcuts BCA', 'QRIS Kopi Kenangan • 98% confidence • Deduplikasi ±5 menit', 'Rp 45.000', theme.caution, theme);
    addCard(content, 'Top-up GoPay dari BCA', 'Asset-to-Asset Transfer (Bukan Pengeluaran!)', 'Rp 500.000', theme.transfer, theme);
    addCard(content, 'Gaji Bulanan Desember', 'Income:Salary • Posted (Immutable)', '+Rp 10.500.000', theme.income, theme);
    addCard(content, 'Kopi Susu Gula Aren', 'Swipe: Edit (Reversal) | Split Bill | Duplikat', '-Rp 35.000', theme.expense, theme);
    row.appendChild(screen);
  }

  // 4. Center Action (+) — Quick Add Modal
  {
    const { screen, content } = createScreenFrame(`${theme.key}4 — Center (+): Quick Add Modal`, theme, null);
    content.appendChild(makeText('Quick Add (Detent Sheet)', 22, 'Bold', theme.text));
    addCard(content, 'Mode Transaksi', 'Pengeluaran | Pemasukan | Transfer (Asset-to-Asset)', 'Expense', theme.expense, theme);
    addCard(content, '4 Jalur Input Resmi iOS', 'Manual Numpad • VisionKit OCR • Voice/Chat NLP • Shortcuts Intent', 'Sandbox OK', theme.income, theme);
    addCard(content, 'Nominal Live Ticker', 'Preview angka bergulir + haptic .light per digit', 'Rp 35.000', theme.accent, theme);
    addCard(content, 'Kategori 3D Grid + Akun', 'Makan & Kopi • GoPay • Catatan', null, null, theme);
    addCard(content, 'Custom Numpad (44×44pt+)', '1 2 3 | 4 5 6 | 7 8 9 | 000 0 ⌫', null, null, theme);
    const save = makeAutoFrame('CTA — Simpan Transaksi', 'HORIZONTAL', 8, 16, 14, theme.accent, 16);
    save.primaryAxisAlignItems = 'CENTER';
    save.appendChild(makeText('Simpan Transaksi', 15, 'Bold', '#FFFFFF'));
    content.appendChild(save);
    save.layoutSizingHorizontal = 'FILL';
    row.appendChild(screen);
  }

  // 5. Tab 3 — Analytics
  {
    const { screen, content } = createScreenFrame(`${theme.key}5 — Tab 3: Analytics`, theme, 'Analitik');
    content.appendChild(makeText('Analytics', 26, 'Bold', theme.text));
    addCard(content, 'Ringkasan Arus Kas (Bulan Ini)', 'Masuk Rp 10,5jt • Keluar Rp 4,59jt', '+Rp 5,91jt', theme.income, theme);
    addCard(content, 'Interactive Donut (SectorMark)', 'Tekan/geser arc +8pt • Haptic .selectionChanged • Detail tengah', '40% / 1,8jt', theme.expense, theme);
    addCard(content, 'Bar Chart Arus Kas Bulanan', 'Tumbuh dari baseline 0 • Stagger 40ms • RuleMark tooltip', 'Jul–Des', theme.accent, theme);
    const hs = addCard(content, 'Financial Health Score', 'Budi Analyst (budi_analyst) • Rasio tabungan sehat', '88 / 100', theme.income, theme);
    addProgressBar(hs, 0.88, theme.income, theme.border);
    row.appendChild(screen);
  }

  // 6. Tab 4 — Budgets & Settings
  {
    const { screen, content } = createScreenFrame(`${theme.key}6 — Tab 4: Budgets & Settings`, theme, 'Budget');
    content.appendChild(makeText('Budgets & Settings', 24, 'Bold', theme.text));
    const b1 = addCard(content, 'Makanan & Kopi', 'Rp 1.400.000 / Rp 2.500.000 (Emerald < 70%)', '56%', theme.income, theme);
    addProgressBar(b1, 0.56, theme.income, theme.border);
    const b2 = addCard(content, 'Transportasi', 'Rp 680.000 / Rp 800.000 (Amber 70–90%)', '85%', theme.caution, theme);
    addProgressBar(b2, 0.85, theme.caution, theme.border);
    const b3 = addCard(content, 'Belanja & Hiburan', 'Rp 1.080.000 / Rp 1.000.000 (Crimson > 90%)', '108%', theme.expense, theme);
    addProgressBar(b3, 1.0, theme.expense, theme.border);
    addCard(content, 'Streak Hemat 14 Hari!', '3D Trophy Milestone + Confetti 2.2s', 'Celebrate', theme.accent, theme);
    addCard(content, 'Sync · Split Bill · Ekspor · Widgets', 'Supabase RLS • Equal/Exact/Itemized • CSV/PDF/AES-GCM • WidgetKit', null, null, theme);
    row.appendChild(screen);
  }

  // 7. Sub-Surface — Virtual Card Vault (Apple Wallet–Style 3D Stack)
  {
    const { screen, content } = createScreenFrame(`${theme.key}7 — Vault: Kartu Virtual`, theme, 'Home');
    content.appendChild(makeText('Kartu Virtual', 26, 'Bold', theme.text));
    addCard(content, 'BCA Debit (GPN)', 'Terhubung: BCA Utama •••••• 4821 • Exp 05/28', 'Rp 14.500.000', theme.accent, theme);
    const cc = addCard(content, 'Mandiri Visa Credit (Active)', 'Limit 10jt • Tagihan tgl 25 • 3D Flip Reveal', '24% Limit', theme.income, theme);
    addProgressBar(cc, 0.24, theme.income, theme.border);
    addCard(content, 'GoPay Virtual (QRIS)', 'Terhubung: GoPay •••••• 3318 • Siap salin VA', 'Rp 850.000', theme.text, theme);
    addCard(content, 'Flazz e-Money', 'Prepaid •••••• 7742 • Saldo Lokal', 'Rp 250.000', theme.caution, theme);
    addCard(content, 'Keamanan Keychain Vault', 'NO PAN/CVV di Cloud • Reveal FaceID + Auto-Hide 30 dtk • Tombol Bekukan Kartu', 'Vault OK', theme.income, theme);
    row.appendChild(screen);
  }

  return row;
}

function tryCreateVariables() {
  try {
    if (!figma.variables || typeof figma.variables.createVariableCollection !== 'function') {
      return 'Variables API tidak tersedia — dilewati.';
    }
    const collection = figma.variables.createVariableCollection('Budgely Semantic Tokens');
    const modeA = collection.modes[0].modeId;
    collection.renameMode(modeA, 'Candidate A — HIG Clay');

    const modeIDs = [modeA];
    // Free plan may limit variable collection to 1 mode; guard gracefully
    try {
      modeIDs.push(collection.addMode('Candidate B — Bento Glass'));
      modeIDs.push(collection.addMode('Candidate C — Executive Dark'));
    } catch (_err) {
      // Keep single mode if plan restricts additional modes
    }

    const tokenKeys = ['bg', 'card', 'border', 'text', 'muted', 'accent', 'income', 'caution', 'expense', 'transfer'];
    tokenKeys.forEach((k) => {
      const v = figma.variables.createVariable(`color/${k}`, collection, 'COLOR');
      for (let i = 0; i < modeIDs.length; i++) {
        v.setValueForMode(modeIDs[i], hexToRgb(CANDIDATES[i][k]));
      }
    });
    return `Variables dibuat (${modeIDs.length} mode).`;
  } catch (err) {
    return `Variables dilewati: ${err && err.message ? err.message : 'unknown'}`;
  }
}

async function run() {
  await Promise.all([
    figma.loadFontAsync({ family: 'Inter', style: 'Regular' }),
    figma.loadFontAsync({ family: 'Inter', style: 'Medium' }),
    figma.loadFontAsync({ family: 'Inter', style: 'Semi Bold' }),
    figma.loadFontAsync({ family: 'Inter', style: 'Bold' }),
  ]);

  const page = figma.createPage();
  page.name = 'Budgely — 3 UI Candidates (iOS 18)';
  figma.currentPage = page;

  const varsStatus = tryCreateVariables();
  const createdRows = [];
  let yOffset = 0;
  for (const theme of CANDIDATES) {
    const row = buildSixScreensForCandidate(theme);
    row.x = 0;
    row.y = yOffset;
    page.appendChild(row);
    createdRows.push(row);
    yOffset += row.height + 96;
  }

  figma.viewport.scrollAndZoomIntoView(createdRows);
  figma.notify(`Selesai! 21 layar Auto-Layout dibuat (termasuk Kartu Virtual). ${varsStatus}`);
  figma.closePlugin();
}

run().catch((err) => {
  figma.notify(`Error: ${err && err.message ? err.message : err}`);
  figma.closePlugin();
});
