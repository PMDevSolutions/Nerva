#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# security-scan.sh - Security scanning for Nerva API projects
# Usage: ./scripts/security-scan.sh [--json] [--audit-only] [--patterns-only] [--level <low|moderate|high|critical>] [--no-fail]
#
# Audit level, fail-on-vulnerability and lockfile policy come from
# security.audit.* in .claude/pipeline.config.json; flags override.
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
API_DIR="$(common_api_dir)"

OUTPUT_JSON=false
AUDIT_ONLY=false
PATTERNS_ONLY=false
ISSUES_FOUND=0
JSON_RESULTS=()

# Policy from .claude/pipeline.config.json (security.audit.*); flags override.
AUDIT_LEVEL="$(common_config_get 'security.audit.level' moderate)"
FAIL_ON_VULN="$(common_config_get 'security.audit.failOnVulnerability' true)"
CHECK_LOCKFILE="$(common_config_get 'security.audit.checkLockfile' true)"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)          OUTPUT_JSON=true; shift ;;
    --audit-only)    AUDIT_ONLY=true; shift ;;
    --patterns-only) PATTERNS_ONLY=true; shift ;;
    --level)         AUDIT_LEVEL="$2"; shift 2 ;;
    --no-fail)       FAIL_ON_VULN=false; shift ;;
    *)               error "Unknown option: $1"; exit 1 ;;
  esac
done

if [[ ! -d "$API_DIR" ]]; then
  error "API directory not found at: $API_DIR"
  exit 1
fi

cd "$API_DIR"

add_issue() {
  local severity="$1" category="$2" message="$3" file="${4:-}" line="${5:-}"
  ISSUES_FOUND=$((ISSUES_FOUND + 1))

  if [[ "$OUTPUT_JSON" == true ]]; then
    JSON_RESULTS+=("{\"severity\":\"$severity\",\"category\":\"$category\",\"message\":\"$message\",\"file\":\"$file\",\"line\":\"$line\"}")
  else
    case "$severity" in
      critical) echo -e "  ${RED}[CRITICAL]${NC} $message" ;;
      high)     echo -e "  ${RED}[HIGH]${NC} $message" ;;
      medium)   echo -e "  ${YELLOW}[MEDIUM]${NC} $message" ;;
      low)      echo -e "  ${BLUE}[LOW]${NC} $message" ;;
    esac
    if [[ -n "$file" ]]; then
      echo -e "    File: $file${line:+:$line}"
    fi
  fi
}

run_audit() {
  info "Running pnpm audit for known vulnerabilities (level: $AUDIT_LEVEL)..."
  echo ""
  if ! have_cmd pnpm; then
    error "pnpm is not installed."
    return 1
  fi

  if [[ "$CHECK_LOCKFILE" == true && ! -f "pnpm-lock.yaml" ]]; then
    add_issue "medium" "lockfile" "pnpm-lock.yaml is missing; dependency versions are not pinned (security.audit.checkLockfile)"
  fi

  AUDIT_OUTPUT=$(pnpm audit --audit-level "$AUDIT_LEVEL" 2>&1) || true

  # Here-string, not a pipe: under pipefail, grep -q can end echo early (SIGPIPE)
  # and turn a match into a failure.
  if grep -q "No known vulnerabilities found" <<< "$AUDIT_OUTPUT"; then
    success "No known vulnerabilities in dependencies."
  else
    warn "Vulnerabilities detected:"
    echo "$AUDIT_OUTPUT"
    CRITICAL_COUNT=$(echo "$AUDIT_OUTPUT" | grep -ci "critical" || true)
    HIGH_COUNT=$(echo "$AUDIT_OUTPUT" | grep -ci "high" || true)
    [[ "$CRITICAL_COUNT" -gt 0 ]] && add_issue "critical" "dependency" "$CRITICAL_COUNT critical vulnerability(ies)"
    [[ "$HIGH_COUNT" -gt 0 ]] && add_issue "high" "dependency" "$HIGH_COUNT high severity vulnerability(ies)"
  fi
  echo ""
}

run_pattern_scan() {
  info "Scanning for common API security anti-patterns..."
  echo ""

  SRC_DIR="$API_DIR/src"
  if [[ ! -d "$SRC_DIR" ]]; then
    warn "No src/ directory found. Skipping pattern scan."
    return
  fi

  # Hardcoded secrets
  info "Checking for hardcoded secrets..."
  for pattern in \
    'password\s*[:=]\s*["'"'"'][^"'"'"']{3,}' \
    'secret\s*[:=]\s*["'"'"'][^"'"'"']{3,}' \
    'api[_-]?key\s*[:=]\s*["'"'"'][^"'"'"']{3,}' \
    'token\s*[:=]\s*["'"'"'][A-Za-z0-9+/=]{10,}' \
    'Bearer\s+[A-Za-z0-9._-]{20,}' \
    'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'; do
    MATCHES=$(grep -rnE "$pattern" "$SRC_DIR" --include="*.ts" 2>/dev/null | grep -v node_modules | grep -v ".test." | grep -v ".spec." || true)
    if [[ -n "$MATCHES" ]]; then
      while IFS= read -r match; do
        FILE=$(echo "$match" | cut -d: -f1)
        LINE=$(echo "$match" | cut -d: -f2)
        add_issue "critical" "hardcoded-secret" "Possible hardcoded secret" "$FILE" "$LINE"
      done <<< "$MATCHES"
    fi
  done

  # SQL injection
  info "Checking for SQL injection risks..."
  for pattern in \
    'query\s*\(\s*`[^`]*\$\{' \
    'execute\s*\(\s*`[^`]*\$\{' \
    'raw\s*\(\s*`[^`]*\$\{'; do
    MATCHES=$(grep -rnE "$pattern" "$SRC_DIR" --include="*.ts" 2>/dev/null | grep -v node_modules | grep -v ".test." || true)
    if [[ -n "$MATCHES" ]]; then
      while IFS= read -r match; do
        FILE=$(echo "$match" | cut -d: -f1)
        LINE=$(echo "$match" | cut -d: -f2)
        add_issue "high" "sql-injection" "Possible SQL injection via string interpolation" "$FILE" "$LINE"
      done <<< "$MATCHES"
    fi
  done

  # Rate limiting
  info "Checking for rate limiting..."
  HAS_RATE_LIMIT=false
  while IFS= read -r file; do
    grep -qE "(rateLimiter|rateLimit|rate-limit|throttle)" "$file" 2>/dev/null && HAS_RATE_LIMIT=true
  done < <(find "$SRC_DIR" -name "index.ts" -o -name "app.ts" 2>/dev/null)
  [[ "$HAS_RATE_LIMIT" == false ]] && add_issue "medium" "rate-limiting" "No rate limiting middleware detected"

  # CORS
  info "Checking for CORS configuration..."
  HAS_CORS=false
  while IFS= read -r file; do
    grep -qE "(cors|CORS)" "$file" 2>/dev/null && HAS_CORS=true
  done < <(find "$SRC_DIR" -name "index.ts" -o -name "app.ts" 2>/dev/null)
  [[ "$HAS_CORS" == false ]] && add_issue "medium" "cors" "No CORS middleware detected"

  # Console.log
  info "Checking for console.log statements..."
  LOG_COUNT=$(grep -rn "console\.log" "$SRC_DIR" --include="*.ts" 2>/dev/null | grep -v node_modules | grep -v ".test." | grep -v ".spec." | wc -l | tr -d ' ' || true)
  [[ "$LOG_COUNT" -gt 0 ]] && add_issue "low" "logging" "Found $LOG_COUNT console.log statement(s) - use structured logger"

  echo ""
}

echo ""
echo -e "${CYAN}============================================${NC}"
echo -e "${CYAN} Nerva Security Scan${NC}"
echo -e "${CYAN}============================================${NC}"
echo ""

[[ "$PATTERNS_ONLY" == false ]] && run_audit
[[ "$AUDIT_ONLY" == false ]] && run_pattern_scan

if [[ "$OUTPUT_JSON" == true ]]; then
  # ${arr[*]+...} keeps an empty array from tripping set -u on bash 3.2 (macOS).
  JOINED=$(IFS=,; echo "${JSON_RESULTS[*]+"${JSON_RESULTS[*]}"}")
  echo "{\"scan_date\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"issues_count\":$ISSUES_FOUND,\"issues\":[$JOINED]}"
else
  echo -e "${CYAN}============================================${NC}"
  if [[ "$ISSUES_FOUND" -eq 0 ]]; then
    success "Security scan complete. No issues found."
  else
    warn "Security scan complete. Found $ISSUES_FOUND issue(s)."
    echo "  Run with --json for machine-readable output."
  fi
  echo -e "${CYAN}============================================${NC}"
fi

if [[ "$ISSUES_FOUND" -gt 0 ]]; then
  if [[ "$FAIL_ON_VULN" == true ]]; then
    exit 1
  fi
  warn "Issues found but security.audit.failOnVulnerability is false (or --no-fail); exiting 0."
fi
exit 0
