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

const BG = "#15162a";
const ACCENT = "#5E5CE6";
const FONT = '-apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", Arial, sans-serif';

/** Pieces of the recording (public/take.mp4, seconds) with their captions. */
const clips = [
  { from: 0.9, to: 7.0, title: "Notifications, in the island", sub: "Open them, reply, or close them without leaving your work." },
  { from: 8.0, to: 16.6, title: "Everything one click away", sub: "History, file shelf, quick tools and settings." },
  { from: 17.8, to: 23.6, title: "Live activities", sub: "Charging, volume, brightness, audio devices and more." },
  { from: 24.6, to: 28.2, title: "Timers, like on iPhone", sub: "Grows for a moment, then settles into the pill." },
];

/** Fade the recording's edges into the background. */
const EDGE_Y = "linear-gradient(to bottom, transparent 0%, black 1.2%, black 50%, transparent 88%)";
const EDGE_X = "linear-gradient(to right, transparent 0%, black 12%, black 88%, transparent 100%)";

const INTRO = Math.round(2.4 * FPS);
const OUTRO = Math.round(2.8 * FPS);
const FADE = 8;

const clipFrames = clips.map((c) => Math.round((c.to - c.from) * FPS));
export const demoDuration = INTRO + clipFrames.reduce((a, b) => a + b, 0) + OUTRO;

export const Demo: React.FC = () => {
  let start = INTRO;
  return (
    <AbsoluteFill style={{ background: BG, fontFamily: FONT, color: "white" }}>
      <Glow />
      <Sequence durationInFrames={INTRO}>
        <Intro />
      </Sequence>
      {clips.map((c, i) => {
        const from = start;
        start += clipFrames[i];
        return (
          <Sequence key={i} from={from} durationInFrames={clipFrames[i]}>
            <Clip clip={c} frames={clipFrames[i]} />
          </Sequence>
        );
      })}
      <Sequence from={start} durationInFrames={OUTRO}>
        <Outro />
      </Sequence>
    </AbsoluteFill>
  );
};

/** Soft colored light behind everything. */
const Glow: React.FC = () => {
  const frame = useCurrentFrame();
  const x = 50 + Math.sin(frame / 90) * 6;
  return (
    <AbsoluteFill
      style={{
        background: `radial-gradient(60% 55% at ${x}% 30%, rgba(94,92,230,0.28), rgba(19,18,28,0) 70%)`,
      }}
    />
  );
};

const fadeInOut = (frame: number, total: number) =>
  interpolate(frame, [0, FADE, total - FADE, total], [0, 1, 1, 0], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

const Logo: React.FC<{ size: number }> = ({ size }) => (
  <img src={staticFile("icon.svg")} style={{ width: size, height: size }} />
);

const Intro: React.FC = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame, fps, config: { damping: 14, mass: 0.7 } });
  const text = interpolate(frame, [10, 24], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const out = interpolate(frame, [INTRO - FADE, INTRO], [1, 0], { extrapolateLeft: "clamp" });
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", opacity: out }}>
      <div style={{ transform: `scale(${0.6 + pop * 0.4})`, opacity: pop }}>
        <Logo size={190} />
      </div>
      <div
        style={{
          marginTop: 28,
          fontSize: 96,
          fontWeight: 800,
          letterSpacing: -2,
          opacity: text,
          transform: `translateY(${(1 - text) * 18}px)`,
        }}
      >
        Rynamic
      </div>
      <div style={{ marginTop: 6, fontSize: 38, color: "rgba(255,255,255,0.65)", opacity: text }}>
        A Dynamic Island for your Mac
      </div>
    </AbsoluteFill>
  );
};

const Clip: React.FC<{ clip: (typeof clips)[number]; frames: number }> = ({ clip, frames }) => {
  const frame = useCurrentFrame();
  const opacity = fadeInOut(frame, frames);
  const rise = interpolate(frame, [0, 14], [24, 0], {
    extrapolateRight: "clamp",
    easing: Easing.out(Easing.cubic),
  });
  return (
    <AbsoluteFill style={{ opacity }}>
      <div style={{ position: "absolute", top: 92, width: "100%", textAlign: "center", transform: `translateY(${rise}px)` }}>
        <div style={{ fontSize: 68, fontWeight: 800, letterSpacing: -1.5 }}>{clip.title}</div>
        <div style={{ fontSize: 32, marginTop: 14, color: "rgba(255,255,255,0.6)" }}>{clip.sub}</div>
      </div>
      {/* The recording: 600x420 pt at 2x, edges faded into the background. */}
      <div
        style={{
          position: "absolute",
          left: (1920 - 1320) / 2,
          top: 300,
          width: 1320,
          height: 924,
          WebkitMaskImage: `${EDGE_Y}, ${EDGE_X}`,
          WebkitMaskComposite: "source-in",
          maskImage: `${EDGE_Y}, ${EDGE_X}`,
          maskComposite: "intersect",
        }}
      >
        <OffthreadVideo
          src={staticFile("take.mp4")}
          startFrom={Math.round(clip.from * FPS)}
          muted
          style={{ width: "100%", height: "100%" }}
        />
      </div>
    </AbsoluteFill>
  );
};

const Outro: React.FC = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame, fps, config: { damping: 15 } });
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", opacity: Math.min(1, frame / FADE) }}>
      <div style={{ display: "flex", alignItems: "center", gap: 28, transform: `scale(${0.85 + pop * 0.15})` }}>
        <Logo size={120} />
        <div style={{ fontSize: 88, fontWeight: 800, letterSpacing: -2 }}>Rynamic</div>
      </div>
      <div
        style={{
          marginTop: 34,
          fontSize: 34,
          padding: "12px 30px",
          borderRadius: 999,
          background: ACCENT,
          fontWeight: 600,
        }}
      >
        Free and open source · MIT
      </div>
      <div style={{ marginTop: 20, fontSize: 28, color: "rgba(255,255,255,0.55)" }}>macOS 14 or later</div>
    </AbsoluteFill>
  );
};
