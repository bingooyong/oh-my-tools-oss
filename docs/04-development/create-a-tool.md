# Create a tool (builtin Vue)

1. Scaffold under `apps/web/src/tools/<tool-id>/` with `index.ts` using `defineTool`.
2. Add the tool export to the correct category in `apps/web/src/tools/index.ts`.
3. Keep pure logic in `*.models.ts` with Vitest coverage.
4. Confirm `createToolRegistry()` picks it up (path unique).
5. If it is a first-usable MVP tool, update `MVP_TOOL_*` freeze + anti-drift tests.

Do **not** hand-edit parallel sidebar/route lists for navigation.
