#pragma once

#include <string>
#include <string_view>

namespace graphite::text {

std::string_view trim(std::string_view s);
// Collapses runs of whitespace (including newlines) into single spaces.
std::string collapseWhitespace(std::string_view s);
// Cuts at a UTF-8 boundary at or below `maxBytes`, appending an ellipsis when cut.
std::string truncate(std::string_view s, std::size_t maxBytes);
// Case-insensitive ASCII substring search.
bool containsIgnoreCase(std::string_view haystack, std::string_view needle);
// Number of UTF-8 code points.
std::size_t utf8Length(std::string_view s);
// Byte offset of the code-point boundary at or before `byte`.
std::size_t utf8Floor(std::string_view s, std::size_t byte);
std::string lower(std::string_view s);
// Escapes a string for single-line inclusion in a prompt (newlines -> spaces, collapses whitespace).
std::string oneLine(std::string_view s);

} // namespace graphite::text
