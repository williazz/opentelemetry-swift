import type { ReactNode } from "react";
import "./style.css";

export const metadata = { title: "Session replay: Next.js" };

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
