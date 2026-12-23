<?php

/** @generate-class-entries */

/**
 * @var int
 * @cvalue IDLE_CASE_UPPER
 */
const MB_CASE_UPPER = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_LOWER
 */
const MB_CASE_LOWER = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_TITLE
 */
const MB_CASE_TITLE = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_FOLD
 */
const MB_CASE_FOLD = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_UPPER | IDLE_CASE_SIMPLE
 */
const MB_CASE_UPPER_SIMPLE = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_LOWER | IDLE_CASE_SIMPLE
 */
const MB_CASE_LOWER_SIMPLE = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_TITLE | IDLE_CASE_SIMPLE
 */
const MB_CASE_TITLE_SIMPLE = UNKNOWN;
/**
 * @var int
 * @cvalue IDLE_CASE_FOLD | IDLE_CASE_SIMPLE
 */
const MB_CASE_FOLD_SIMPLE = UNKNOWN;

function readline(?string $prompt = null): string|false {}
function readline_add_history(string $prompt): true {}

function mb_language(?string $language = null): string|bool {}
function mb_internal_encoding(?string $encoding = null): string|bool {}
/** @implementation-alias mb_internal_encoding */
function mb_regex_encoding(?string $encoding = null): string|bool {}
/** @implementation-alias mb_internal_encoding */
function mb_http_output(?string $encoding = null): string|bool {}
function mb_substitute_character(string|int|null $substitute_character = null): string|int|bool {}
function mb_detect_order(array|string|null $encoding = null): array|bool {}
function mb_str_split(string $string, int $length = 1, ?string $encoding = null): array {}
function mb_strlen(string $string, ?string $encoding = null): int {}
function mb_strpos(string $haystack, string $needle, int $offset = 0, ?string $encoding = null): int|false {}
function mb_strrpos(string $haystack, string $needle, int $offset = 0, ?string $encoding = null): int|false {}
function mb_stripos(string $haystack, string $needle, int $offset = 0, ?string $encoding = null): int|false {}
function mb_strripos(string $haystack, string $needle, int $offset = 0, ?string $encoding = null): int|false {}
function mb_strstr(string $haystack, string $needle, bool $before_needle = false, ?string $encoding = null): string|false {}
function mb_stristr(string $haystack, string $needle, bool $before_needle = false, ?string $encoding = null): string|false {}
function mb_strrchr(string $haystack, string $needle, bool $before_needle = false, ?string $encoding = null): string|false {}
function mb_substr_count(string $haystack, string $needle, ?string $encoding = null): int {}
function mb_substr(string $string, int $start, ?int $length = null, ?string $encoding = null): string {}
function mb_strcut(string $string, int $start, ?int $length = null, ?string $encoding = null): string {}
function mb_strwidth(string $string, ?string $encoding = null): int {}
function mb_strimwidth(string $string, int $start, int $width, string $trim_marker = "", ?string $encoding = null): string {}
function mb_convert_encoding(array|string $string, string $to_encoding, array|string|null $from_encoding = null): array|string|false {}
function mb_convert_case(string $string, int $mode, ?string $encoding = null): string {}
function mb_strtoupper(string $string, ?string $encoding = null): string {}
function mb_strtolower(string $string, ?string $encoding = null): string {}
function mb_ucfirst(string $string, ?string $encoding = null): string {}
function mb_lcfirst(string $string, ?string $encoding = null): string {}
function mb_trim(string $string, ?string $characters = null, ?string $encoding = null): string {}
function mb_ltrim(string $string, ?string $characters = null, ?string $encoding = null): string {}
function mb_rtrim(string $string, ?string $characters = null, ?string $encoding = null): string {}
function mb_detect_encoding(string $string, array|string|null $encodings = null, bool $strict = false): string|false {}
function mb_list_encodings(): array {}
function mb_check_encoding(array|string|null $value = null, ?string $encoding = null): bool {}
function mb_scrub(string $string, ?string $encoding = null): string {}
function mb_ord(string $string, ?string $encoding = null): int|false {}
function mb_chr(int $codepoint, ?string $encoding = null): string|false {}
function mb_str_pad(string $string, int $length, string $pad_string = " ", int $pad_type = STR_PAD_RIGHT, ?string $encoding = null): string {}
