import { ReplayDemo } from "./replay-demo";

export default function Page() {
  return (
    <main>
      <a href="/">All frameworks</a>
      <h1 data-testid="framework">Next.js</h1>
      <ReplayDemo source="/next/session.json.gz" />
    </main>
  );
}
