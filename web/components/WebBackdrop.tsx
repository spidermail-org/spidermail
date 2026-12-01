/*
 * The icon's web, drawn large behind the hero: threads from one hub, joined by strands that sag
 * toward it (the same rule as design/icon/make-icon.py). Decoration only.
 */
const HUB = { x: 600, y: -30 };
const ANGLES = Array.from({ length: 11 }, (_, i) => 15 + i * 15); // degrees, left to right below the hub
const RINGS = [130, 250, 390, 550, 730];

const at = (deg: number, r: number) => {
  const a = (deg * Math.PI) / 180;
  return `${(HUB.x - Math.cos(a) * r).toFixed(1)} ${(HUB.y + Math.sin(a) * r).toFixed(1)}`;
};

export default function WebBackdrop() {
  const spokes = ANGLES.map((a) => `M${HUB.x} ${HUB.y} L${at(a, 980)}`).join(" ");
  const strands = RINGS.flatMap((r) =>
    ANGLES.slice(0, -1).map((a, i) => `M${at(a, r)} Q${at((a + ANGLES[i + 1]) / 2, r * 0.9)} ${at(ANGLES[i + 1], r)}`),
  ).join(" ");
  return (
    <svg
      aria-hidden
      viewBox="0 0 1200 760"
      preserveAspectRatio="xMidYMin slice"
      className="pointer-events-none absolute inset-x-0 top-0 -z-10 h-[760px] w-full"
      style={{ maskImage: "radial-gradient(70% 85% at 50% 0%, #000 20%, transparent 78%)", WebkitMaskImage: "radial-gradient(70% 85% at 50% 0%, #000 20%, transparent 78%)" }}
    >
      <path d={`${spokes} ${strands}`} fill="none" stroke="var(--web)" strokeWidth="1" vectorEffect="non-scaling-stroke" />
    </svg>
  );
}
