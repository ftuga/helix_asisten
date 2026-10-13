#!/usr/bin/env bash
# test-helix-metricas.sh — context dimension must measure the PROJECT instruction
# files, not only the global CLAUDE.md. Uses a throwaway CLAUDE_CONFIG_DIR.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
METRICAS="$SCRIPT_DIR/../../claude/helpers/helix-metricas.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ✓ $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  ✗ $1"; }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi }

GLOBAL="$TMP/config"
mkdir -p "$GLOBAL"
# Small global file: any context problem reported must come from the project.
printf '# global\n- rule\n' > "$GLOBAL/CLAUDE.md"

run() { CLAUDE_CONFIG_DIR="$GLOBAL" bash "$METRICAS" "$1"; }
ctx_problems() { python3 -c 'import sys,json; print("\n".join(json.load(sys.stdin)["scores"]["contexto"]["problemas"]))'; }
field() { python3 -c "import sys,json; d=json.load(sys.stdin); print(d$1)"; }

echo "▶ proyecto con CLAUDE.md enorme (913 líneas, ~56 KB)"
BIG="$TMP/proj_big"; mkdir -p "$BIG/.claude/memory"
touch "$BIG/.claude/memory/helix-analysis.md"
python3 -c "print('\n'.join('- regla larga de proyecto número %d con bastante texto de relleno' % i for i in range(913)))" > "$BIG/CLAUDE.md"
OUT=$(run "$BIG")
check "reporta el CLAUDE.md del proyecto" "grep -q 'CLAUDE.md del proyecto' <<<\"\$(ctx_problems <<<\"\$OUT\")\""
check "recomienda /doctor prompt-audit" "grep -q 'prompt-audit' <<<\"\$(ctx_problems <<<\"\$OUT\")\""
check "contexto < 100" "[[ \$(field \"['scores']['contexto']['valor']\" <<<\"\$OUT\") -lt 100 ]]"
check "expone líneas del proyecto" "[[ \$(field \"['instrucciones']['proyecto_lineas']\" <<<\"\$OUT\") -eq 913 ]]"

echo "▶ proyecto con muchos archivos en .claude/ (skills/commands/agents)"
EXT="$TMP/proj_ext"; mkdir -p "$EXT/.claude/memory" "$EXT/.claude/commands" "$EXT/.claude/agents"
touch "$EXT/.claude/memory/helix-analysis.md"
for i in 1 2 3 4 5 6; do python3 -c "print('x'*6000)" > "$EXT/.claude/commands/c$i.md"; done
OUT=$(run "$EXT")
check "recomienda prompt-audit por .claude/ extenso" "grep -q 'prompt-audit' <<<\"\$(ctx_problems <<<\"\$OUT\")\""

echo "▶ rules sin 'paths:' cuentan como siempre cargadas"
RUL="$TMP/proj_rules"; mkdir -p "$RUL/.claude/memory" "$RUL/.claude/rules"
touch "$RUL/.claude/memory/helix-analysis.md"
python3 -c "print('r'*130000)" > "$RUL/.claude/rules/big.md"
printf -- '---\npaths: ["src/**"]\n---\n' > "$RUL/.claude/rules/scoped.md"
python3 -c "print('s'*50000)" >> "$RUL/.claude/rules/scoped.md"
OUT=$(run "$RUL")
check "total siempre cargado incluye la rule global y excluye la condicional" \
  "[[ \$(field \"['instrucciones']['total_chars']\" <<<\"\$OUT\") -gt 130000 && \$(field \"['instrucciones']['total_chars']\" <<<\"\$OUT\") -lt 170000 ]]"
check "reporta el total sobre el límite" "grep -q 'en total' <<<\"\$(ctx_problems <<<\"\$OUT\")\""

echo "▶ proyecto limpio (CLAUDE.md corto, sin .claude/ extenso)"
OKP="$TMP/proj_ok"; mkdir -p "$OKP/.claude/memory"
touch "$OKP/.claude/memory/helix-analysis.md"
printf '# proyecto\n- una regla\n' > "$OKP/CLAUDE.md"
OUT=$(run "$OKP")
check "sin problemas de contexto" "[[ -z \"\$(ctx_problems <<<\"\$OUT\")\" ]]"
check "contexto = 100" "[[ \$(field \"['scores']['contexto']['valor']\" <<<\"\$OUT\") -eq 100 ]]"

echo "▶ AGENTS.md enlazado a CLAUDE.md no se cuenta dos veces"
LNK="$TMP/proj_link"; mkdir -p "$LNK/.claude/memory"
touch "$LNK/.claude/memory/helix-analysis.md"
python3 -c "print('\n'.join('- r%d' % i for i in range(401)))" > "$LNK/CLAUDE.md"
ln -s CLAUDE.md "$LNK/AGENTS.md"
OUT=$(run "$LNK")
check "401 líneas, no 802" "[[ \$(field \"['instrucciones']['proyecto_lineas']\" <<<\"\$OUT\") -eq 401 ]]"

echo "▶ un .claude/ sin permisos no rompe el script"
DEN="$TMP/proj_denied"; mkdir -p "$DEN/.claude" "$DEN/sub"
chmod 000 "$DEN/.claude"
OUT=$(run "$DEN/sub" 2>/dev/null)
chmod 700 "$DEN/.claude"
check "devuelve JSON válido" "python3 -c 'import sys,json; json.load(sys.stdin)' <<<\"\$OUT\" 2>/dev/null"

echo "▶ el global grande se sigue midiendo"
python3 -c "print('\n'.join('- g%d' % i for i in range(602)))" > "$GLOBAL/CLAUDE.md"
OUT=$(run "$OKP")
check "reporta el CLAUDE.md global" "grep -q 'CLAUDE.md global en 602 líneas' <<<\"\$(ctx_problems <<<\"\$OUT\")\""
check "claude_md_lineas sigue siendo el global (compatibilidad)" "[[ \$(field \"['claude_md_lineas']\" <<<\"\$OUT\") -eq 602 ]]"

echo
echo "Resultado: $PASS ok, $FAIL fallos"
[[ $FAIL -eq 0 ]]
