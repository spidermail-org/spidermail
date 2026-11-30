/* For the container healthcheck. Touches nothing. */
export function GET() {
  return Response.json({ ok: true });
}
