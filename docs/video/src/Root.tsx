import { Composition } from "remotion";
import { filmDuration, FPS, MacDemo, MacDemoShort } from "./MacFilm";

export const Root: React.FC = () => (
  <>
    <Composition id="Demo" component={MacDemo} durationInFrames={filmDuration} fps={FPS} width={1920} height={1080} />
    <Composition id="DemoShort" component={MacDemoShort} durationInFrames={filmDuration} fps={FPS} width={1080} height={1920} />
  </>
);
