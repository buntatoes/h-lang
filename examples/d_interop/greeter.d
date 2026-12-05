module greeter;

import std.string : toStringz;
import std.conv : text;

class DAccount {
    string owner;
    long balance;

    this(string owner, long initial) {
        this.owner = owner;
        this.balance = initial;
    }

    long deposit(long amount) {
        balance += amount;
        return balance;
    }

    const(char)* summaryCstr() {
        // Allocates dynamically on the D GC heap.
        return toStringz(text(owner, ":", balance));
    }
}

extern(C) void* d_account_new(const(char)* name, long initial) {
    import core.stdc.string : strlen;
    auto slice = name[0 .. strlen(name)].idup;
    auto acct = new DAccount(slice, initial);
    return cast(void*)acct;
}

extern(C) long d_account_deposit(void* ptr, long amount) {
    auto acct = cast(DAccount)ptr;
    return acct.deposit(amount);
}

extern(C) const(char)* d_account_summary(void* ptr) {
    auto acct = cast(DAccount)ptr;
    return acct.summaryCstr();
}
