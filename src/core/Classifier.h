#pragma once

#include <string>
#include <string_view>
#include <vector>

#include "core/Category.h"

namespace graphite {

struct Classification {
    Category category = Category::General;
    float confidence = 0.0f; // 0..1, how clearly the text points at `category`
};

// Assigns a functional category to a card from its title and body.
//
// A weighted lexicon of terms and short phrases, matched against stemmed
// tokens (camelCase/snake_case aware) with the title weighted above the body.
// No model, no network: it costs microseconds and a few kilobytes, so it can
// run on every keystroke. People can always override the result by hand.
class Classifier {
public:
    static Classification classify(std::string_view title, std::string_view body);

    // Exposed for tests and tooling.
    static std::vector<std::string> tokenize(std::string_view text);
    static std::string stem(std::string_view word);
};

} // namespace graphite
