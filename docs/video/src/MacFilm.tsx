import {
  AbsoluteFill,
  Easing,
  interpolate,
  OffthreadVideo,
  Sequence,
  spring,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";

export const FPS = 30;
const FONT = '-apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", Arial, sans-serif';
const MONO = '"SF Mono", Menlo, Monaco, monospace';

/** The island recording (public/island.webm): the top 1280x540 pt of the screen, transparent. */
const REC_SECONDS = 48;
const OUTRO = 3.6;
/** Parts of the recording that are kept (seconds); the gaps between them are cut. */
const KEEP: [number, number][] = [[0, 35.3], [36.7, 38.6], [39.4, REC_SECONDS]];
const KEPT = KEEP.reduce((n, [a, b]) => n + b - a, 0);
export const filmDuration = Math.round((KEPT + OUTRO) * FPS);

/** Film time to recording time. */
function recTime(ft: number): number {
  let acc = 0;
  for (const [a, b] of KEEP) {
    if (ft <= acc + b - a) return a + ft - acc;
    acc += b - a;
  }
  return REC_SECONDS + ft - KEPT;
}

/** The kept parts as film sequences: where each starts in the film, and in the recording. */
const PIECES = (() => {
  let at = 0;
  return KEEP.map(([a, b]) => {
    const p = { from: Math.round(at * FPS), dur: Math.round((b - a) * FPS), startFrom: Math.round(a * FPS) };
    at += b - a;
    return p;
  });
})();

/** Screen of the mock MacBook, in points (same as the recording). */
const SW = 1280;
const SH = 800;
const BEZEL = 22;
const LID_W = SW + BEZEL * 2;
const LID_H = SH + BEZEL * 2 + 10;
/** The Mac is laid out K times larger and the camera zooms out by K, so close-ups stay sharp. */
const K = 2.5;

// MARK: - Camera

/** A camera key: look at (fx, fy) on the screen, zoom s, tilt ax (down), ay (sideways), roll az. */
type Cam = { t: number; fx: number; fy: number; s: number; ax: number; ay: number; az: number; sweep?: boolean; tx?: number };

const FRONT = { ax: -6, ay: 0, az: 0 };
const keys: Cam[] = [
  // Cinematic 1: from high on the left, down to the island and along the top edge to the right.
  { t: 0.0, fx: 640, fy: 500, s: 0.55, ax: -22, ay: 40, az: 0 },
  { t: 2.6, fx: 560, fy: 40, s: 2.2, ax: -40, ay: 28, az: 2, sweep: true },
  { t: 7.6, fx: 700, fy: 50, s: 2.3, ax: -34, ay: -24, az: -2, sweep: true },
  // Steady, straight on.
  { t: 8.6, fx: 640, fy: 160, s: 1.6, ...FRONT },
  { t: 15.2, fx: 640, fy: 160, s: 1.6, ...FRONT },
  // Code: close on the island so thinking, reading and writing can be read.
  // (tx: where to look in the vertical video, which has no room beside the island)
  { t: 16.0, fx: 390, fy: 290, s: 1.5, tx: 640, ...FRONT },
  { t: 24.4, fx: 390, fy: 290, s: 1.5, tx: 640, ...FRONT },
  // Context card beside the island.
  { t: 25.2, fx: 700, fy: 290, s: 1.3, tx: 796, ...FRONT },
  { t: 28.0, fx: 700, fy: 290, s: 1.3, tx: 796, ...FRONT },
  // The web opens on the desktop, the island still on top.
  { t: 28.9, fx: 640, fy: 400, s: 1.2, ...FRONT },
  { t: 32.5, fx: 640, fy: 400, s: 1.2, ...FRONT },
  // Live activities and the timer.
  { t: 33.3, fx: 640, fy: 30, s: 2.2, ...FRONT },
  { t: 43.4, fx: 640, fy: 30, s: 2.2, ...FRONT },
  // Cinematic 2: pull back and swing round to the right.
  { t: 46.4, fx: 640, fy: 560, s: 0.5, ax: -22, ay: -30, az: 0, sweep: true },
  { t: REC_SECONDS + OUTRO, fx: 640, fy: 600, s: 0.46, ax: -24, ay: -40, az: 0, sweep: true },
];

const snap = Easing.bezier(0.16, 1, 0.3, 1);
const smooth = Easing.inOut(Easing.cubic);

function camAt(t: number): Cam {
  if (t <= keys[0].t) return keys[0];
  for (let i = 0; i < keys.length - 1; i++) {
    const a = keys[i], b = keys[i + 1];
    if (t <= b.t) {
      const p = (b.sweep ? smooth : snap)((t - a.t) / (b.t - a.t));
      const m = (x: number, y: number) => x + (y - x) * p;
      const ax_ = a.tx ?? a.fx, bx_ = b.tx ?? b.fx;
      return { t, tx: m(ax_, bx_), fx: m(a.fx, b.fx), fy: m(a.fy, b.fy), s: m(a.s, b.s), ax: m(a.ax, b.ax), ay: m(a.ay, b.ay), az: m(a.az, b.az) };
    }
  }
  return keys[keys.length - 1];
}

// MARK: - Captions

const captions: { from: number; to: number; title: string; sub: string; right?: boolean }[] = [
  { from: 2.2, to: 8.0, title: "Notifications, in the island", sub: "Open, reply or close without leaving your work." },
  { from: 8.8, to: 15.1, title: "Stacks, shelf and quick tools", sub: "Messages from one sender stack like on iPhone." },
  { from: 15.8, to: 24.4, title: "Vibe code from the notch", sub: "Watch it think, read and write, right in the notch." },
  { from: 24.8, to: 28.2, title: "See your context", sub: "How full the window is, and what fills it." },
  { from: 28.9, to: 32.6, title: "Continue on the web", sub: "One click opens the session in OpenCode web.", right: true },
  { from: 33.0, to: 39.4, title: "Live activities", sub: "Charging, volume, brightness and more." },
  { from: 39.8, to: 45.2, title: "Timers, like on iPhone", sub: "Grows for a moment, then settles into the pill." },
];

type Layout = "wide" | "tall";

export const MacDemo: React.FC = () => <Film layout="wide" />;
export const MacDemoShort: React.FC = () => <Film layout="tall" />;

const Film: React.FC<{ layout: Layout }> = ({ layout }) => {
  const frame = useCurrentFrame();
  const { width, height } = useVideoConfig();
  const t = recTime(frame / FPS);
  const c = camAt(t);
  const tall = layout === "tall";
  // The vertical frame is narrower: zoom out on wide shots, a bit less on close-ups.
  const s = tall ? c.s * (c.s < 1.2 ? 0.62 : 0.82) : c.s;
  const fx = (tall ? c.tx ?? c.fx : c.fx) + BEZEL;
  const fy = c.fy + BEZEL;
  return (
    <AbsoluteFill style={{ background: "#0a0a0d", fontFamily: FONT, color: "white", overflow: "hidden" }}>
      <div style={{ position: "absolute", inset: 0, perspective: 2200, perspectiveOrigin: "50% 45%" }}>
        <div
          style={{
            position: "absolute",
            left: width / 2,
            top: height * (tall ? 0.42 : 0.46),
            transformStyle: "preserve-3d",
            transformOrigin: "0 0",
            transform: `scale(${s / K}) rotateX(${c.ax}deg) rotateY(${c.ay}deg) rotateZ(${c.az}deg) translate(${-fx * K}px, ${-fy * K}px)`,
          }}
        >
          <div style={{ zoom: K, transformStyle: "preserve-3d" } as React.CSSProperties}>
            <MacBook t={t} />
          </div>
        </div>
      </div>
      <Captions t={t} layout={layout} />
      <Sequence from={Math.round(KEPT * FPS) - 6}>
        <Outro layout={layout} />
      </Sequence>
    </AbsoluteFill>
  );
};

// MARK: - Background

const Aurora: React.FC = () => {
  const f = useCurrentFrame();
  const a = 50 + Math.sin(f / 80) * 20;
  const b = 50 + Math.cos(f / 110) * 24;
  return (
    <AbsoluteFill
      style={{
        background: "transparent",
      }}
    />
  );
};

const Vignette: React.FC = () => (
  <AbsoluteFill style={{ background: "transparent", pointerEvents: "none" }} />
);

// MARK: - MacBook

/** Lid leaning back a little, aluminium base lying toward the viewer. */
const BASE_D = 880;
const MacBook: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ position: "relative", width: LID_W, height: LID_H, transformStyle: "preserve-3d" }}>
    {/* Shadow on the table, under the base */}
    <div
      style={{
        position: "absolute",
        left: -160,
        top: LID_H,
        width: LID_W + 320,
        height: BASE_D + 200,
        transformOrigin: "50% 0",
        transform: "rotateX(78deg) translateZ(-26px)",
        background: "rgba(0,0,0,0.6)",
        borderRadius: "50%",
        filter: "blur(60px)",
      }}
    />
    {/* Base: aluminium deck hinged at the bottom of the lid */}
    <div
      style={{
        position: "absolute",
        left: -50,
        top: LID_H,
        width: LID_W + 100,
        height: BASE_D,
        transformOrigin: "50% 0",
        transform: "rotateX(78deg)",
        transformStyle: "preserve-3d",
        borderRadius: "6px 6px 40px 40px",
        background: "#cfd0d6",
      }}
    >
      {/* Keyboard well */}
      <div
        style={{
          position: "absolute",
          left: 150,
          right: 150,
          top: 70,
          height: 430,
          borderRadius: 2.4,
          background: "#a9aab2",
          boxShadow: "inset 0 2px 6px rgba(0,0,0,0.25)",
        }}
      >
        <Keyboard />
      </div>
      {/* Trackpad */}
      <div
        style={{
          position: "absolute",
          left: "50%",
          top: 540,
          width: 560,
          height: 300,
          marginLeft: -280,
          borderRadius: 2.4,
          background: "#c6c7ce",
          boxShadow: "inset 0 0 0 1.5px rgba(0,0,0,0.08)",
        }}
      />
      {/* Front edge (thickness) */}
      <div
        style={{
          position: "absolute",
          left: 0,
          right: 0,
          bottom: 0,
          height: 26,
          transformOrigin: "50% 100%",
          transform: "rotateX(-90deg)",
          borderRadius: "0 0 14px 14px",
          background: "#8a8b92",
        }}
      />
    </div>
    {/* Lid, leaning back from the hinge */}
    <div
      style={{
        position: "absolute",
        inset: 0,
        transformOrigin: "50% 100%",
        transform: "none",
        transformStyle: "preserve-3d",
      }}
    >
      {/* Back of the lid (thickness) */}
      <div style={{ position: "absolute", inset: 0, borderRadius: 2.4, background: "#9a9ba3", transform: "translateZ(-12px)" }} />
      <div
        style={{
          position: "absolute",
          inset: 0,
          borderRadius: 2.4,
          background: "#050506",
          boxShadow: "0 0 0 2.5px #c4c5cd, 0 0 0 4px #7d7e86",
        }}
      />
      <div
        style={{
          position: "absolute",
          left: BEZEL,
          top: BEZEL,
          width: SW,
          height: SH,
          borderRadius: 2.4,
          overflow: "hidden",
          background: "#000",
        }}
      >
        <Desktop t={t} />
        {PIECES.map((p) => (
          <Sequence key={p.from} from={p.from} durationInFrames={p.dur} layout="none">
            <OffthreadVideo
              src={staticFile("island.webm")}
              startFrom={p.startFrom}
              transparent
              muted
              style={{ position: "absolute", left: 0, top: 0, width: SW, height: 540 }}
            />
          </Sequence>
        ))}
        <div
          style={{
            position: "absolute",
            inset: 0,
            background: "transparent",
            pointerEvents: "none",
          }}
        />
      </div>
      <div style={{ position: "absolute", left: LID_W / 2 - 3, top: 8, width: 6, height: 6, borderRadius: 2.4, background: "#1c1d24" }} />
      {/* Hinge */}
      <div
        style={{
          position: "absolute",
          left: 120,
          right: 120,
          bottom: -10,
          height: 12,
          borderRadius: 2.4,
          background: "#3a3a40",
        }}
      />
    </div>
  </div>
);

const Keyboard: React.FC = () => {
  const rows = [14, 14, 13, 12, 11];
  return (
    <div style={{ position: "absolute", left: 18, right: 18, top: 22, display: "flex", flexDirection: "column", gap: 10 }}>
      {rows.map((n, r) => (
        <div key={r} style={{ display: "flex", gap: 10, justifyContent: "center" }}>
          {Array.from({ length: n }).map((_, i) => (
            <div
              key={i}
              style={{
                width: r === 4 && i === 5 ? 330 : 64,
                height: 66,
                borderRadius: 2.4,
                background: "#18181c",
                boxShadow: "inset 0 -2px 0 rgba(255,255,255,0.06)",
              }}
            />
          ))}
        </div>
      ))}
    </div>
  );
};

// MARK: - Desktop (sample content: someone reading docs and coding)

const Desktop: React.FC<{ t: number }> = ({ t }) => (
  <div style={{ position: "absolute", inset: 0, fontFamily: FONT }}>
    <div
      style={{
        position: "absolute",
        inset: 0,
        background: "#3b3363",
      }}
    />
    <MenuBar />
    <DocsWindow t={t} />
    <EditorWindow t={t} />
    <WebWindow t={t} />
    <Cursor t={t} />
  </div>
);

const MenuBar: React.FC = () => (
  <div
    style={{
      position: "absolute",
      left: 0,
      right: 0,
      top: 0,
      height: 24,
      background: "rgba(20,10,30,0.35)",
      backdropFilter: "blur(20px)",
      display: "flex",
      alignItems: "center",
      padding: "0 14px",
      gap: 18,
      fontSize: 13,
      color: "rgba(255,255,255,0.92)",
    }}
  >
    <div style={{ width: 13, height: 13, borderRadius: 2.4, background: "rgba(255,255,255,0.9)" }} />
    <b>Editor</b>
    <span>File</span>
    <span>Edit</span>
    <span>View</span>
    <span>Go</span>
    <div style={{ flex: 1 }} />
    <span>Sat 13 Dec 9:41</span>
  </div>
);

const Window: React.FC<{ x: number; y: number; w: number; h: number; dark?: boolean; title: string; children: React.ReactNode }> = ({
  x, y, w, h, dark, title, children,
}) => (
  <div
    style={{
      position: "absolute",
      left: x,
      top: y,
      width: w,
      height: h,
      borderRadius: 2.4,
      overflow: "hidden",
      background: dark ? "#1b1a24" : "#fbfaf8",
      boxShadow: "0 24px 60px rgba(0,0,0,0.45), 0 0 0 1px rgba(255,255,255,0.12)",
    }}
  >
    <div
      style={{
        height: 34,
        display: "flex",
        alignItems: "center",
        gap: 8,
        padding: "0 14px",
        background: dark ? "#24232f" : "#efede9",
        borderBottom: `1px solid ${dark ? "#2f2e3b" : "#e2dfd9"}`,
      }}
    >
      {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
        <div key={c} style={{ width: 12, height: 12, borderRadius: 2.4, background: c }} />
      ))}
      <div style={{ flex: 1, textAlign: "center", fontSize: 12.5, color: dark ? "#a9a7b8" : "#6f6c66", marginRight: 50 }}>{title}</div>
    </div>
    <div style={{ position: "relative", height: h - 34, overflow: "hidden" }}>{children}</div>
  </div>
);

const DOC_TEXT = [
  "Theming",
  "Every screen reads its colors from one Palette, so switching between light and dark is a single call.",
  "Define the palette",
  "Colors live in src/theme/Colors.swift. Each color has a light and a dark value; the app picks one when the theme changes.",
  "Apply a theme",
  "Call Theme.apply(.dark) from anywhere. Views update on their own because they observe the current theme.",
  "Remember the choice",
  "Store the user's choice in settings and apply it at launch, before the first window appears.",
  "Accessibility",
  "Check contrast in both themes. Text should stay readable at the smallest size the app uses.",
];

const DocsWindow: React.FC<{ t: number }> = ({ t }) => {
  // Reading: scroll a bit, pause, scroll again.
  const y = -((t * 14) % 520) - Math.sin(t / 2) * 6;
  return (
    <Window x={70} y={150} w={600} h={600} title="docs.weather.dev / Theming">
      <div style={{ position: "absolute", left: 40, right: 40, top: y + 30, color: "#2b2926" }}>
        {[0, 1].map((k) => (
          <div key={k}>
            {DOC_TEXT.map((p, i) =>
              i % 2 === 0 ? (
                <div key={i} style={{ fontSize: i === 0 ? 30 : 19, fontWeight: 700, margin: i === 0 ? "0 0 14px" : "26px 0 8px" }}>{p}</div>
              ) : (
                <div key={i} style={{ fontSize: 15, lineHeight: 1.6, color: "#55524c" }}>{p}</div>
              ),
            )}
            <div
              style={{
                margin: "18px 0",
                padding: "14px 16px",
                borderRadius: 2.4,
                background: "#1f1e29",
                color: "#e6e1ff",
                fontFamily: MONO,
                fontSize: 13,
                lineHeight: 1.6,
              }}
            >
              <div><span style={{ color: "#ff79c6" }}>let</span> theme = Theme.current</div>
              <div>Theme.apply(<span style={{ color: "#8be9fd" }}>.dark</span>)</div>
            </div>
          </div>
        ))}
      </div>
    </Window>
  );
};

const CODE = [
  ["k", "import", "p", " SwiftUI"],
  ["", ""],
  ["k", "struct", "t", " SettingsView", "p", ": View {"],
  ["p", "    @AppStorage(", "s", "\"darkMode\"", "p", ") ", "k", "var", "p", " darkMode = false"],
  ["", ""],
  ["p", "    ", "k", "var", "p", " body: ", "k", "some", "t", " View", "p", " {"],
  ["p", "        Form {"],
  ["p", "            Section(", "s", "\"Appearance\"", "p", ") {"],
  ["p", "                Toggle(", "s", "\"Dark mode\"", "p", ", isOn: $darkMode)"],
  ["p", "                    .onChange(of: darkMode) { _, on ", "k", "in"],
  ["p", "                        Theme.apply(on ? .dark : .light)"],
  ["p", "                    }"],
  ["p", "            }"],
  ["p", "            Section(", "s", "\"Units\"", "p", ") {"],
  ["p", "                Picker(", "s", "\"Temperature\"", "p", ", selection: $unit) {"],
  ["p", "                    Text(", "s", "\"°C\"", "p", ").tag(Unit.celsius)"],
  ["p", "                    Text(", "s", "\"°F\"", "p", ").tag(Unit.fahrenheit)"],
  ["p", "                }"],
  ["p", "            }"],
  ["p", "        }"],
  ["p", "    }"],
  ["p", "}"],
];
const COLORS: Record<string, string> = { k: "#ff79c6", t: "#8be9fd", s: "#f1fa8c", p: "#e8e6f3", "": "#e8e6f3" };

const EditorWindow: React.FC<{ t: number }> = ({ t }) => {
  // Lines appear as if being typed, then the file scrolls gently.
  const shown = Math.min(CODE.length, Math.floor(3 + t * 0.9));
  const scroll = Math.max(0, (t - 26) * 6) % 120;
  return (
    <Window x={600} y={110} w={620} h={560} dark title="SettingsView.swift — weather-app">
      <div style={{ position: "absolute", left: 0, top: 14 - scroll, right: 0, fontFamily: MONO, fontSize: 13.5, lineHeight: "23px" }}>
        {CODE.slice(0, shown).map((line, i) => (
          <div key={i} style={{ display: "flex", whiteSpace: "pre" }}>
            <span style={{ width: 46, textAlign: "right", paddingRight: 16, color: "#5d5a70" }}>{i + 1}</span>
            {Array.from({ length: line.length / 2 }).map((_, j) => (
              <span key={j} style={{ color: COLORS[line[j * 2]] }}>{line[j * 2 + 1]}</span>
            ))}
            {i === shown - 1 && Math.floor(t * 2) % 2 === 0 && (
              <span style={{ width: 2, height: 18, marginTop: 3, background: "#e8e6f3" }} />
            )}
          </div>
        ))}
      </div>
    </Window>
  );
};

/** OpenCode web opened from the island (sample session), shown from 28.4s. Layout after OpenCode web. */
const WebWindow: React.FC<{ t: number }> = ({ t }) => {
  const { fps } = useVideoConfig();
  if (t < 28.4) return null;
  const p = spring({ frame: Math.round((t - 28.4) * fps), fps, config: { damping: 18, stiffness: 160 } });
  const BG = "#161616", LINE = "#2a2a2a", TXT = "#e6e6e6", MUTED = "#8a8a8a";
  const typed = "Also remember the choice for each user";
  const n = Math.max(0, Math.min(typed.length, Math.floor((t - 29.3) * 22)));
  const sent = t > 31.2;
  const dots = ".".repeat(1 + (Math.floor(t * 3) % 3));
  const stat = (k: string, v: string) => (
    <div key={k} style={{ marginBottom: 16 }}>
      <div style={{ color: MUTED, fontSize: 12.5 }}>{k}</div>
      <div style={{ color: TXT, fontSize: 14, marginTop: 4 }}>{v}</div>
    </div>
  );
  const chip = (x: string) => (
    <span style={{ fontFamily: MONO, fontSize: 12.5, background: "#262626", borderRadius: 5, padding: "1px 6px" }}>{x}</span>
  );
  return (
    <div style={{ position: "absolute", inset: 0, opacity: p, transform: `translateY(${(1 - p) * 40}px) scale(${0.96 + p * 0.04})` }}>
      <div
        style={{
          position: "absolute",
          left: 90,
          top: 110,
          width: 1100,
          height: 650,
          borderRadius: 12,
          overflow: "hidden",
          background: "#0e0e0e",
          color: TXT,
          boxShadow: "0 30px 80px rgba(0,0,0,0.55), 0 0 0 1px rgba(255,255,255,0.12)",
        }}
      >
        {/* Browser chrome */}
        <div style={{ height: 34, display: "flex", alignItems: "center", gap: 8, padding: "0 14px", background: "#1d1d1d", borderBottom: `1px solid ${LINE}` }}>
          {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
            <div key={c} style={{ width: 12, height: 12, borderRadius: 6, background: c }} />
          ))}
          <div style={{ marginLeft: 60, width: 380, height: 22, borderRadius: 6, background: "#0e0e0e", color: MUTED, fontSize: 12, display: "flex", alignItems: "center", padding: "0 12px" }}>
            localhost:4096
          </div>
        </div>
        {/* App tab bar */}
        <div style={{ height: 40, display: "flex", alignItems: "center", gap: 18, padding: "0 16px", fontSize: 13 }}>
          {["▭", "⌕", "◷"].map((g) => (
            <span key={g} style={{ color: MUTED, fontSize: 15 }}>{g}</span>
          ))}
          <div style={{ display: "flex", alignItems: "center", gap: 8, padding: "6px 14px", borderRadius: 8, background: "#1f1f1f" }}>
            <span style={{ width: 18, height: 18, borderRadius: 4, background: "#3a3a3a", fontSize: 11, display: "grid", placeItems: "center" }}>W</span>
            Add a dark mode toggle
          </div>
          <span style={{ color: MUTED, fontSize: 16 }}>+</span>
        </div>
        <div style={{ display: "flex", gap: 10, padding: "0 10px 10px", height: 650 - 34 - 40 }}>
          {/* Chat */}
          <div style={{ flex: 1, position: "relative", background: BG, borderRadius: 10, border: `1px solid ${LINE}` }}>
            <div style={{ height: 44, display: "flex", alignItems: "center", gap: 8, padding: "0 16px", fontSize: 13.5, borderBottom: `1px solid ${LINE}` }}>
              <span style={{ width: 18, height: 18, borderRadius: 4, background: "#3a3a3a", fontSize: 11, display: "grid", placeItems: "center" }}>W</span>
              <span style={{ color: MUTED }}>weather-app</span>
              <span style={{ color: MUTED }}>/</span>
              <span>Add a dark mode toggle</span>
              <span style={{ color: MUTED }}>···</span>
              <div style={{ flex: 1 }} />
              <span style={{ width: 13, height: 13, borderRadius: 7, border: "2px solid #6a6a6a", borderRightColor: TXT }} />
              <span style={{ color: MUTED }}>{sent ? "43k" : "42k"}</span>
            </div>
            <div style={{ padding: "16px 40px", fontSize: 14, lineHeight: 1.6 }}>
              <div>
                Done: <b>Settings → Appearance</b> now has a <i>Dark mode</i> toggle. It calls {chip("Theme.apply()")} when it changes, and {chip("SettingsView.swift")} got four new lines.
              </div>
              <div style={{ color: MUTED, fontSize: 12.5, marginTop: 6 }}>Build · Claude Sonnet · 14s · 96 tok/s</div>
              {sent && (
                <div style={{ display: "flex", justifyContent: "flex-end", margin: "18px 0" }}>
                  <div style={{ background: "#262626", borderRadius: 12, padding: "9px 16px" }}>{typed}</div>
                </div>
              )}
              {sent && t < 32.0 && <div style={{ color: MUTED }}>Thinking{dots}</div>}
              {t >= 32.0 && (
                <>
                  <div style={{ color: MUTED, fontSize: 13 }}>read {chip("src/SettingsStore.swift")}</div>
                  <div style={{ color: MUTED, marginTop: 6 }}>Writing{dots}</div>
                </>
              )}
            </div>
            {/* Composer */}
            <div style={{ position: "absolute", left: 24, right: 24, bottom: 18, height: 84, borderRadius: 12, border: "1px solid #333", background: "#1a1a1a", padding: "12px 14px", fontSize: 13.5 }}>
              <div style={{ color: !sent && n > 0 ? TXT : "#6f6f6f" }}>
                {!sent && n > 0 ? typed.slice(0, n) : "Ask anything, / for commands, @ for context..."}
                {!sent && n > 0 && Math.floor(t * 2) % 2 === 0 && <span style={{ display: "inline-block", width: 2, height: 16, marginLeft: 1, background: TXT, verticalAlign: "middle" }} />}
              </div>
              <div style={{ position: "absolute", left: 14, right: 12, bottom: 10, display: "flex", alignItems: "center", gap: 18, fontSize: 13 }}>
                <span style={{ color: MUTED, fontSize: 16 }}>+</span>
                <span>Build ⌄</span>
                <span style={{ color: MUTED }}>Anthropic /</span>
                <span style={{ marginLeft: -12 }}>Claude Sonnet ⌄</span>
                <div style={{ flex: 1 }} />
                <span style={{ width: 28, height: 28, borderRadius: 7, background: "#3a3a3a", display: "grid", placeItems: "center" }}>↑</span>
              </div>
            </div>
          </div>
          {/* Context panel */}
          <div style={{ width: 270, background: BG, borderRadius: 10, border: `1px solid ${LINE}` }}>
            <div style={{ height: 44, display: "flex", alignItems: "center", padding: "0 12px", borderBottom: `1px solid ${LINE}` }}>
              <div style={{ display: "flex", alignItems: "center", gap: 8, padding: "5px 12px", borderRadius: 8, background: "#1f1f1f", fontSize: 13 }}>
                <span style={{ width: 11, height: 11, borderRadius: 6, border: "2px solid #6a6a6a", borderRightColor: TXT }} />
                Context ×
              </div>
            </div>
            <div style={{ padding: "16px 18px" }}>
              {stat("Session", "Add a dark mode toggle")}
              {stat("Messages", sent ? "9" : "8")}
              {stat("Provider", "Anthropic")}
              {stat("Model", "Claude Sonnet")}
              {stat("Context Limit", "200,000")}
              {stat("Total Tokens", sent ? "42,970" : "41,912")}
              {stat("Usage", sent ? "21%" : "20%")}
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};

const Cursor: React.FC<{ t: number }> = ({ t }) => {
  const x = 400 + Math.sin(t / 3.1) * 280 + Math.sin(t / 1.3) * 30;
  const y = 470 + Math.cos(t / 2.7) * 160;
  return (
    <svg width="22" height="30" viewBox="0 0 22 30" style={{ position: "absolute", left: x, top: y, filter: "drop-shadow(0 2px 3px rgba(0,0,0,0.4))" }}>
      <path d="M2 2 L2 24 L8 18.5 L12 28 L16 26.3 L12.2 17 L20 17 Z" fill="black" stroke="white" strokeWidth="1.6" strokeLinejoin="round" />
    </svg>
  );
};

// MARK: - Text

const Captions: React.FC<{ t: number; layout: Layout }> = ({ t, layout }) => {
  const c = captions.find((x) => t >= x.from - 0.2 && t <= x.to + 0.3);
  if (!c) return null;
  const tall = layout === "tall";
  const inT = interpolate(t, [c.from, c.from + 0.45], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const outT = interpolate(t, [c.to - 0.3, c.to + 0.2], [1, 0], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const o = Math.min(inT, outT);
  return (
    <>
    <div
      style={{
        position: "absolute",
        left: 0,
        right: 0,
        bottom: 0,
        height: tall ? 760 : 420,
        opacity: o,
        background: "transparent",
      }}
    />
    <div
      style={{
        position: "absolute",
        left: tall ? 70 : c.right ? undefined : 110,
        right: tall ? 70 : c.right ? 110 : undefined,
        textAlign: !tall && c.right ? "right" : "left",
        bottom: tall ? 260 : 110,
        opacity: o,
        transform: `translateY(${(1 - inT) * 26}px)`,
        textShadow: "0 6px 30px rgba(0,0,0,0.6)",
        background: "rgba(10,10,13,0.82)",
        padding: tall ? "30px 38px" : "26px 36px",
        borderRadius: 28,
      }}
    >
      <div style={{ fontSize: tall ? 82 : 76, fontWeight: 800, letterSpacing: -2.2, lineHeight: 1.02 }}>{c.title}</div>
      <div style={{ fontSize: tall ? 38 : 34, marginTop: 14, color: "rgba(255,255,255,0.75)" }}>{c.sub}</div>
    </div>
    </>
  );
};

const Outro: React.FC<{ layout: Layout }> = ({ layout }) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame: frame - 10, fps, config: { damping: 14 } });
  const tall = layout === "tall";
  return (
    <AbsoluteFill
      style={{
        alignItems: "center",
        justifyContent: "center",
        background: `rgba(10,10,13,${Math.min(0.72, frame / 30)})`,
      }}
    >
      <div style={{ opacity: pop, transform: `scale(${0.85 + pop * 0.15})`, display: "flex", flexDirection: "column", alignItems: "center" }}>
        <div style={{ display: "flex", flexDirection: tall ? "column" : "row", alignItems: "center", gap: 30 }}>
          <img
            src={staticFile("icon.svg")}
            style={{ width: tall ? 200 : 130, height: tall ? 200 : 130, filter: "drop-shadow(0 24px 50px rgba(236,72,153,0.45))" }}
          />
          <div style={{ fontSize: tall ? 110 : 96, fontWeight: 800, letterSpacing: -2.5 }}>Rynamic</div>
        </div>
        <div style={{ marginTop: 18, fontSize: tall ? 42 : 36, color: "rgba(255,255,255,0.75)" }}>A Dynamic Island for your Mac</div>
        <div
          style={{
            marginTop: 34,
            fontSize: tall ? 38 : 32,
            padding: "14px 34px",
            borderRadius: 2.4,
            background: "#8b5cf6",
            fontWeight: 650,
            boxShadow: "0 16px 40px rgba(139,92,246,0.45)",
          }}
        >
          Free and open source · MIT
        </div>
      </div>
    </AbsoluteFill>
  );
};
