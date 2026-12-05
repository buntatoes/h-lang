#pragma once

/*
 * Portable C++17 header exercising namespaces, enum classes, classes,
 * constructor/method overloads, std::string, static methods, free functions,
 * and C++ exceptions stopped at the extern "C" wrapper boundary.
 */

#include <cstdint>
#include <stdexcept>
#include <string>

namespace acme::ledger {

class Ledger;

enum class EntryKind : int32_t {
  Deposit = 1,
  Withdraw = 2,
  Fee = 3
};

class Ledger {
public:
  Ledger(const Ledger&) = delete;

  explicit Ledger(const std::string& owner)
      : owner_(owner), balance_(0), last_kind_(EntryKind::Deposit), last_note_("open") {}

  Ledger(const std::string& owner, int64_t opening_balance)
      : owner_(owner),
        balance_(opening_balance),
        last_kind_(EntryKind::Deposit),
        last_note_("open") {
    if (opening_balance < 0) {
      throw std::invalid_argument("opening balance cannot be negative");
    }
  }

  /* Apply an entry without a note. */
  int64_t apply(EntryKind kind, int64_t amount) {
    return apply(kind, amount, "");
  }

  /* Overloaded apply taking a multi-line signature and an explicit note. */
  int64_t apply(
    EntryKind kind,
    int64_t amount,
    const std::string& note
  ) {
    if (amount <= 0) {
      throw std::invalid_argument("amount must be positive");
    }
    if (kind == EntryKind::Deposit) {
      balance_ += amount;
    } else if (kind == EntryKind::Withdraw) {
      if (amount > balance_) {
        throw std::runtime_error("insufficient funds");
      }
      balance_ -= amount;
    } else {
      balance_ -= amount;
    }
    last_kind_ = kind;
    last_note_ = note;
    return balance_;
  }

  int64_t balance() const noexcept {
    return balance_;
  }

  std::string owner() const {
    return owner_;
  }

  std::string last_note() const {
    return last_note_;
  }

  EntryKind last_kind() const noexcept {
    return last_kind_;
  }

  std::string summary(const std::string& prefix) const {
    std::string out = prefix;
    out += owner_;
    out += "=";
    out += std::to_string(balance_);
    if (!last_note_.empty()) {
      out += "(";
      out += last_note_;
      out += ")";
    }
    return out;
  }

  static std::string kind_name(EntryKind kind) {
    switch (kind) {
      case EntryKind::Deposit:
        return "deposit";
      case EntryKind::Withdraw:
        return "withdraw";
      case EntryKind::Fee:
        return "fee";
    }
    return "unknown";
  }

private:
  std::string owner_;
  int64_t balance_;
  EntryKind last_kind_;
  std::string last_note_;
};

inline std::string format_tag(const std::string& label, EntryKind kind) {
  return label + ":" + Ledger::kind_name(kind);
}

} // namespace acme::ledger
