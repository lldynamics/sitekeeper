#!/usr/bin/env bash
set -euo pipefail

strict=0
if [[ "${1:-}" == "--strict" ]]; then
  strict=1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"
source "$repo_root/scripts/lib/localization_search.sh"

targets=(
  "Sources"
  "Widget"
)

exclude_path_pattern='Phase2ThumbnailValidationView\.swift|^Sources/Resources/|\.lproj/'
interpolated_pattern='(?:String\(localized:|AppLocalization\.string\()\s*"[^"]*\\\('
hardcoded_ui_pattern='Text\(\"[^\"]*[\p{Han}][^\"]*\"\)|Label\(\"[^\"]*[\p{Han}][^\"]*\"|Button\(\"[^\"]*[\p{Han}][^\"]*\"|TextField\(\"[^\"]*[\p{Han}][^\"]*\"|Section\(\"[^\"]*[\p{Han}][^\"]*\"\)|Toggle\(\"[^\"]*[\p{Han}][^\"]*\"|Picker\(\"[^\"]*[\p{Han}][^\"]*\"|LabeledContent\(\"[^\"]*[\p{Han}][^\"]*\"|Menu\(\"[^\"]*[\p{Han}][^\"]*\"|navigationTitle\(\"[^\"]*[\p{Han}][^\"]*\"|ContentUnavailableView\(\"[^\"]*[\p{Han}][^\"]*\"|alert\(\"[^\"]*[\p{Han}][^\"]*\"|confirmationDialog\(\"[^\"]*[\p{Han}][^\"]*\"|accessibilityLabel\(\"[^\"]*[\p{Han}][^\"]*\"|accessibilityHint\(\"[^\"]*[\p{Han}][^\"]*\"|help\(\"[^\"]*[\p{Han}][^\"]*\"|prompt:\s*\"[^\"]*[\p{Han}][^\"]*\"|configurationDisplayName\(\"[^\"]*[\p{Han}][^\"]*\"|description\(\"[^\"]*[\p{Han}][^\"]*\"'
supporting_copy_pattern='hint:\s*\"[^\"]*[\p{Han}][^\"]*\"|presentError\(\"[^\"]*[\p{Han}][^\"]*\"|headline:\s*\"[^\"]*[\p{Han}][^\"]*\"|formula:\s*\"[^\"]*[\p{Han}][^\"]*\"|CalculationResult\.item\(\"[^\"]*[\p{Han}][^\"]*\"|tool:\s*\"[^\"]*[\p{Han}][^\"]*\"|input:\s*\"[^\"]*[\p{Han}][^\"]*\"|title:\s*\"[^\"]*[\p{Han}][^\"]*\"|saveAutoLastStatus\(\"[^\"]*[\p{Han}][^\"]*\"|statusMessage:\s*\"[^\"]*[\p{Han}][^\"]*\"'

interpolated_matches="$(localization_search "$interpolated_pattern" "${targets[@]}" | grep -Ev "$exclude_path_pattern" || true)"
hardcoded_ui_matches="$(localization_search "$hardcoded_ui_pattern" "${targets[@]}" | grep -Ev "$exclude_path_pattern" || true)"
supporting_copy_matches="$(localization_search "$supporting_copy_pattern" "${targets[@]}" | grep -Ev "$exclude_path_pattern" || true)"

interpolated_count="$(printf '%s\n' "$interpolated_matches" | sed '/^$/d' | wc -l | tr -d ' ')"
hardcoded_ui_count="$(printf '%s\n' "$hardcoded_ui_matches" | sed '/^$/d' | wc -l | tr -d ' ')"
supporting_copy_count="$(printf '%s\n' "$supporting_copy_matches" | sed '/^$/d' | wc -l | tr -d ' ')"

echo "Localization audit scope: ${targets[*]}"
echo "Interpolated localized keys: ${interpolated_count}"
if [[ "$interpolated_count" -gt 0 ]]; then
  printf '%s\n' "$interpolated_matches" | head -n 80
fi

echo
echo "Hardcoded Chinese UI strings: ${hardcoded_ui_count}"
if [[ "$hardcoded_ui_count" -gt 0 ]]; then
  printf '%s\n' "$hardcoded_ui_matches" \
    | cut -d: -f1 \
    | sort \
    | uniq -c \
    | sort -nr \
    | head -n 40
fi

echo
echo "Supporting hardcoded Chinese strings: ${supporting_copy_count}"
if [[ "$supporting_copy_count" -gt 0 ]]; then
  printf '%s\n' "$supporting_copy_matches" \
    | cut -d: -f1 \
    | sort \
    | uniq -c \
    | sort -nr \
    | head -n 40
fi

scripts/localization/check_localization_integrity.sh

if [[ "$strict" -eq 1 ]] && [[ "$interpolated_count" -gt 0 || "$hardcoded_ui_count" -gt 0 || "$supporting_copy_count" -gt 0 ]]; then
  exit 1
fi
