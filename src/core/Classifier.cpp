#include "core/Classifier.h"

#include <array>
#include <cctype>
#include <unordered_map>

namespace graphite {

namespace {

struct Term {
    Category category;
    float weight;
};

// Space-separated terms; '_' joins the words of a phrase. Phrases carry more
// weight than single words because they are far less ambiguous.
struct LexiconEntry {
    Category category;
    float weight;
    std::string_view terms;
};

constexpr std::array kLexicon{
    // ---- Interface ---------------------------------------------------------
    LexiconEntry{Category::Interface, 3.0f,
                 "ui ux frontend front-end screen page view component widget button modal dialog form "
                 "dashboard layout navbar sidebar toolbar menu tab panel canvas viewport window react vue "
                 "svelte angular swiftui uikit appkit html css tailwind jsx tsx storyboard onboarding "
                 "homepage webpage landing gui hud overlay tooltip popover inspector editor"},
    LexiconEntry{Category::Interface, 1.5f,
                 "client display render responsive mobile ios android desktop app interface interaction "
                 "input click gesture animation theme dark accessibility navigation routing route view-model "
                 "viewmodel"},
    LexiconEntry{Category::Interface, 4.0f,
                 "user_interface landing_page settings_page front_end design_system component_library "
                 "web_app mobile_app single_page_app user_experience"},

    // ---- Service -----------------------------------------------------------
    LexiconEntry{Category::Service, 3.0f,
                 "api endpoint server backend back-end rest graphql grpc rpc controller handler route microservice "
                 "service gateway middleware express fastapi django flask rails spring nestjs http https "
                 "request response crud"},
    LexiconEntry{Category::Service, 1.5f, "resolver serverless lambda function worker daemon proxy router"},
    LexiconEntry{Category::Service, 4.0f, "rest_api api_gateway web_server http_server backend_service api_layer"},

    // ---- Logic -------------------------------------------------------------
    LexiconEntry{Category::Logic, 3.0f,
                 "logic engine algorithm core domain rule calculation compute solver parser compiler "
                 "interpreter simulation physics scheduler planner reducer state-machine workflow pipeline "
                 "processor transform scoring ranking"},
    LexiconEntry{Category::Logic, 1.5f,
                 "business process manager controller module library utility helper util math geometry "
                 "graph tree search sort filter validate validator converter formatter generator builder "
                 "state store"},
    LexiconEntry{Category::Logic, 4.0f,
                 "business_logic game_loop state_machine core_logic domain_model rules_engine game_engine"},

    // ---- Data --------------------------------------------------------------
    LexiconEntry{Category::Data, 3.0f,
                 "database db sql postgres postgresql mysql sqlite mongo mongodb redis dynamodb firestore "
                 "supabase schema table migration orm prisma storage store persistence cache index record "
                 "dataset warehouse etl blob bucket s3 repository dao entity"},
    LexiconEntry{Category::Data, 1.5f,
                 "data model query row column field json csv file files save load serialize serialization "
                 "backup snapshot document collection key-value"},
    LexiconEntry{Category::Data, 4.0f,
                 "data_model data_layer database_schema object_storage file_storage data_pipeline "
                 "data_warehouse local_storage"},

    // ---- AI ----------------------------------------------------------------
    LexiconEntry{Category::AI, 3.0f,
                 "ai ml llm gpt claude agent agents prompt prompts embedding embeddings vector rag inference "
                 "neural model-training fine-tune finetune classifier transformer diffusion nlp ocr "
                 "recommendation recommender chatbot copilot assistant"},
    LexiconEntry{Category::AI, 1.5f, "model training predict prediction intelligence smart semantic generative tokens"},
    LexiconEntry{Category::AI, 4.0f,
                 "machine_learning deep_learning language_model vector_store vector_database neural_network "
                 "ai_agent computer_vision speech_recognition"},

    // ---- Integration -------------------------------------------------------
    LexiconEntry{Category::Integration, 3.0f,
                 "integration webhook webhooks sdk third-party stripe paypal twilio sendgrid slack discord "
                 "github gitlab shopify plaid oauth-provider connector adapter plugin import export sync "
                 "zapier salesforce hubspot calendar maps"},
    LexiconEntry{Category::Integration, 1.5f, "external vendor provider partner bridge client-library"},
    LexiconEntry{Category::Integration, 4.0f,
                 "third_party payment_gateway external_api payment_processing payments_provider"},

    // ---- Security ----------------------------------------------------------
    LexiconEntry{Category::Security, 3.0f,
                 "auth authentication authorization login logout signup sign-in signin password oauth jwt "
                 "token session permission permissions rbac role roles acl encryption encrypt decrypt "
                 "secret secrets vault security csrf xss sso saml mfa 2fa totp keychain certificate tls ssl "
                 "sandbox firewall compliance gdpr hipaa privacy audit"},
    LexiconEntry{Category::Security, 1.5f, "access identity credential credentials verify hash signing"},
    LexiconEntry{Category::Security, 4.0f,
                 "access_control user_authentication rate_limiting api_key api_keys two_factor sign_up sign_in"},

    // ---- Messaging ---------------------------------------------------------
    LexiconEntry{Category::Messaging, 3.0f,
                 "queue queues kafka rabbitmq sqs pubsub pub-sub event events broker notification "
                 "notifications email emails sms push websocket websockets socket realtime real-time stream "
                 "streaming chat inbox mailer newsletter subscriber subscription broadcast"},
    LexiconEntry{Category::Messaging, 1.5f, "message messages messaging publish subscribe emit listener channel alert alerts"},
    LexiconEntry{Category::Messaging, 4.0f,
                 "message_queue event_bus push_notification push_notifications event_driven job_queue"},

    // ---- Infrastructure ----------------------------------------------------
    LexiconEntry{Category::Infrastructure, 3.0f,
                 "infrastructure infra deploy deployment ci cd devops docker container containers kubernetes "
                 "k8s helm terraform aws gcp azure cloud hosting vercel netlify heroku nginx cdn dns domain "
                 "monitoring logging metrics observability telemetry grafana prometheus sentry cluster "
                 "provisioning release packaging installer cmake makefile bazel"},
    LexiconEntry{Category::Infrastructure, 1.5f,
                 "build environment config configuration server-config scale scaling load uptime backup "
                 "staging production region network networking pipeline"},
    LexiconEntry{Category::Infrastructure, 4.0f,
                 "ci_cd load_balancer build_system github_actions cloud_infrastructure continuous_integration "
                 "continuous_deployment error_tracking"},

    // ---- Testing -----------------------------------------------------------
    LexiconEntry{Category::Testing, 3.0f,
                 "test tests testing qa unittest pytest jest vitest xctest e2e benchmark benchmarks coverage "
                 "mock mocks fixture fixtures assertion regression lint linting fuzz fuzzing playwright "
                 "cypress selenium"},
    LexiconEntry{Category::Testing, 1.5f, "verify verification validation check checks quality smoke"},
    LexiconEntry{Category::Testing, 4.0f,
                 "unit_test unit_tests integration_test integration_tests end_to_end test_suite load_test "
                 "quality_assurance acceptance_test"},

    // ---- Design ------------------------------------------------------------
    LexiconEntry{Category::Design, 3.0f,
                 "design brand branding logo typography font fonts palette color colors illustration icon "
                 "icons mockup mockups wireframe wireframes prototype figma sketch artwork art asset assets "
                 "copy copywriting content video photo photography audio music sound animation storyboard "
                 "visual visuals style styleguide moodboard"},
    LexiconEntry{Category::Design, 1.5f, "look feel aesthetic layout image images media banner graphic graphics write writing"},
    LexiconEntry{Category::Design, 4.0f,
                 "visual_design style_guide brand_identity color_palette sound_design content_strategy "
                 "art_direction"},

    // ---- Planning ----------------------------------------------------------
    LexiconEntry{Category::Planning, 3.0f,
                 "plan planning research requirements requirement spec specification roadmap milestone "
                 "milestones docs documentation readme proposal strategy goal goals objective brainstorm "
                 "discovery analysis interview interviews survey decision decisions timeline budget "
                 "kickoff retrospective scope outline"},
    LexiconEntry{Category::Planning, 1.5f,
                 "idea ideas notes review meeting schedule estimate risk risks market competitor "
                 "competitors audience persona personas launch phase"},
    LexiconEntry{Category::Planning, 4.0f,
                 "user_research market_research product_requirements project_plan technical_design "
                 "design_doc go_to_market user_stories"},
};

struct Lexicon {
    std::unordered_map<std::string, std::vector<Term>> words;
    std::unordered_map<std::string, std::vector<Term>> phrases; // stems joined by ' '
    std::size_t longestPhrase = 1;
};

const Lexicon& lexicon() {
    static const Lexicon lex = [] {
        Lexicon l;
        for (const auto& entry : kLexicon) {
            std::string_view rest = entry.terms;
            while (!rest.empty()) {
                const auto sp = rest.find(' ');
                const std::string_view raw = rest.substr(0, sp);
                rest = sp == std::string_view::npos ? std::string_view{} : rest.substr(sp + 1);
                if (raw.empty()) continue;

                // Phrases use '_'; hyphenated single terms are split like the input is.
                std::string spaced(raw);
                for (char& ch : spaced)
                    if (ch == '_' || ch == '-') ch = ' ';
                const auto tokens = Classifier::tokenize(spaced);
                if (tokens.empty()) continue;
                std::string key;
                for (const auto& t : tokens) {
                    if (!key.empty()) key += ' ';
                    key += t;
                }
                if (tokens.size() == 1) {
                    l.words[key].push_back({entry.category, entry.weight});
                } else {
                    l.phrases[key].push_back({entry.category, entry.weight});
                    l.longestPhrase = std::max(l.longestPhrase, tokens.size());
                }
            }
        }
        return l;
    }();
    return lex;
}

bool endsWith(const std::string& s, std::string_view suffix) {
    return s.size() >= suffix.size() && s.compare(s.size() - suffix.size(), suffix.size(), suffix) == 0;
}

void score(const std::vector<std::string>& tokens, float multiplier,
           std::array<float, kCategoryCount>& scores) {
    const Lexicon& lex = lexicon();
    // Each distinct term counts once per field: repeating a word should not
    // overwhelm the signal from the rest of the text.
    std::unordered_map<std::string, bool> seen;
    for (std::size_t i = 0; i < tokens.size(); ++i) {
        if (!seen[tokens[i]]) {
            seen[tokens[i]] = true;
            if (auto it = lex.words.find(tokens[i]); it != lex.words.end())
                for (const Term& t : it->second) scores[static_cast<std::size_t>(t.category)] += t.weight * multiplier;
        }
        std::string phrase = tokens[i];
        for (std::size_t n = 2; n <= lex.longestPhrase && i + n <= tokens.size(); ++n) {
            phrase += ' ';
            phrase += tokens[i + n - 1];
            if (seen[phrase]) continue;
            if (auto it = lex.phrases.find(phrase); it != lex.phrases.end()) {
                seen[phrase] = true;
                for (const Term& t : it->second)
                    scores[static_cast<std::size_t>(t.category)] += t.weight * multiplier;
            }
        }
    }
}

} // namespace

std::string Classifier::stem(std::string_view word) {
    std::string w(word);
    if (w.size() <= 3) return w;
    if (endsWith(w, "ies") && w.size() > 4) return w.substr(0, w.size() - 3) + "y";
    if (endsWith(w, "ing") && w.size() > 5) return w.substr(0, w.size() - 3);
    if (endsWith(w, "ed") && w.size() > 4) return w.substr(0, w.size() - 2);
    if (endsWith(w, "es") && w.size() > 4) {
        const char c = w[w.size() - 3];
        if (c == 's' || c == 'x' || c == 'z' || c == 'h') return w.substr(0, w.size() - 2);
    }
    if (endsWith(w, "s") && !endsWith(w, "ss") && !endsWith(w, "us") && !endsWith(w, "is"))
        return w.substr(0, w.size() - 1);
    return w;
}

std::vector<std::string> Classifier::tokenize(std::string_view text) {
    std::vector<std::string> out;
    std::string cur;
    auto flush = [&] {
        if (!cur.empty()) {
            out.push_back(stem(cur));
            cur.clear();
        }
    };
    for (std::size_t i = 0; i < text.size(); ++i) {
        const auto ch = static_cast<unsigned char>(text[i]);
        if (std::isalnum(ch)) {
            // Split camelCase: "userAuthService" -> user auth service.
            if (std::isupper(ch) && !cur.empty()) {
                const bool prevLower = std::islower(static_cast<unsigned char>(text[i - 1]));
                const bool nextLower = i + 1 < text.size() && std::islower(static_cast<unsigned char>(text[i + 1]));
                if (prevLower || (nextLower && std::isupper(static_cast<unsigned char>(text[i - 1])))) flush();
            }
            cur += static_cast<char>(std::tolower(ch));
        } else if (ch >= 0x80) {
            cur += static_cast<char>(ch); // keep UTF-8 bytes; they simply won't match
        } else {
            flush();
        }
    }
    flush();
    return out;
}

Classification Classifier::classify(std::string_view title, std::string_view body) {
    std::array<float, kCategoryCount> scores{};
    score(tokenize(title), 2.5f, scores);
    score(tokenize(body), 1.0f, scores);

    std::size_t best = 0;
    float total = 0.0f;
    for (std::size_t i = 1; i < kCategoryCount; ++i) {
        total += scores[i];
        if (scores[i] > scores[best]) best = i;
    }
    constexpr float kMinimumEvidence = 2.5f;
    if (best == 0 || scores[best] < kMinimumEvidence) return {Category::General, 0.0f};

    // Confidence blends dominance over the other categories with the absolute
    // amount of evidence, so one weak keyword never reads as "certain".
    const float dominance = scores[best] / total;
    const float evidence = std::min(1.0f, scores[best] / 10.0f);
    return {static_cast<Category>(best), std::clamp(dominance * 0.6f + evidence * 0.4f, 0.0f, 1.0f)};
}

} // namespace graphite
