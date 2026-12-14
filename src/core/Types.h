#pragma once

#include <algorithm>
#include <cstdint>

namespace graphite {

using CardId = std::uint32_t;
using EdgeId = std::uint32_t;
inline constexpr CardId kNoCard = 0;
inline constexpr EdgeId kNoEdge = 0;

// A position on the board. Cards occupy whole cells of a fixed grid: column 0,
// row 0 is the top-left cell, columns grow rightwards and rows downwards. The
// pixel size of a cell is a presentation concern and lives in the app.
struct Cell {
    int col = 0;
    int row = 0;

    constexpr Cell() = default;
    constexpr Cell(int col_, int row_) : col(col_), row(row_) {}

    constexpr Cell operator+(Cell o) const { return {col + o.col, row + o.row}; }
    constexpr Cell operator-(Cell o) const { return {col - o.col, row - o.row}; }
    constexpr bool operator==(const Cell&) const = default;
    // Reading order: left to right by column, then top to bottom.
    constexpr bool before(Cell o) const { return col != o.col ? col < o.col : row < o.row; }

    std::uint64_t key() const {
        return (std::uint64_t(std::uint32_t(col)) << 32) | std::uint32_t(row);
    }
};

// An inclusive block of cells.
struct CellRange {
    Cell min;
    Cell max;

    constexpr int cols() const { return max.col - min.col + 1; }
    constexpr int rows() const { return max.row - min.row + 1; }
    constexpr bool contains(Cell c) const {
        return c.col >= min.col && c.row >= min.row && c.col <= max.col && c.row <= max.row;
    }
    void include(Cell c) {
        min.col = std::min(min.col, c.col);
        min.row = std::min(min.row, c.row);
        max.col = std::max(max.col, c.col);
        max.row = std::max(max.row, c.row);
    }
};

// Packed 0xAABBGGRR, matching the renderer's native color layout.
struct Color {
    std::uint32_t abgr = 0xFF000000;

    static constexpr Color rgb(std::uint8_t r, std::uint8_t g, std::uint8_t b, std::uint8_t a = 255) {
        return Color{(std::uint32_t(a) << 24) | (std::uint32_t(b) << 16) | (std::uint32_t(g) << 8) | r};
    }
    static constexpr Color hex(std::uint32_t rgbHex, std::uint8_t a = 255) {
        return rgb((rgbHex >> 16) & 0xFF, (rgbHex >> 8) & 0xFF, rgbHex & 0xFF, a);
    }

    constexpr std::uint8_t r() const { return abgr & 0xFF; }
    constexpr std::uint8_t g() const { return (abgr >> 8) & 0xFF; }
    constexpr std::uint8_t b() const { return (abgr >> 16) & 0xFF; }
    constexpr std::uint8_t a() const { return (abgr >> 24) & 0xFF; }
    constexpr std::uint32_t toRgbHex() const { return (std::uint32_t(r()) << 16) | (std::uint32_t(g()) << 8) | b(); }

    constexpr Color withAlpha(float alpha) const {
        const auto a8 = static_cast<std::uint8_t>(std::clamp(alpha, 0.0f, 1.0f) * 255.0f + 0.5f);
        return rgb(r(), g(), b(), a8);
    }
    // Linear blend towards `o` by t in [0,1].
    Color mix(Color o, float t) const {
        auto lerp = [t](std::uint8_t a, std::uint8_t b) {
            return static_cast<std::uint8_t>(float(a) + (float(b) - float(a)) * t + 0.5f);
        };
        return rgb(lerp(r(), o.r()), lerp(g(), o.g()), lerp(b(), o.b()), lerp(a(), o.a()));
    }
    constexpr bool operator==(const Color&) const = default;
};

} // namespace graphite
