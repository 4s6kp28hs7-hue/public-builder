// Made by tools/cheatsheets/build.py from tools/cheatsheets/*.txt: change those files, not this one.

enum CheatSheetText {
    static let c = ##"""
= C | C17 · runs in the app
@ Basics
|#include <stdio.h>
|
|int main(void) {
|    int age = 36;
|    printf("I am %d\n", age);
|    return 0;               // 0 = all right
|}
`// comment`, `/* comment */`: until the end of the line, on more lines. Every command ends with `;`.
`#include <stdio.h>`: takes a library. `#include "mine.h"`: takes a file of yours.
`int x = 5, y;`: variables. Without a value they contain anything: always give them one.
`const int MAX = 10;`: can't be changed. `#define MAX 10`: replaces the word before compiling.
`+ - * /`, `%` (remainder of integers), `x += 1`, `x++`. `7 / 2` is `3`, `7 / 2.0` is `3.5`.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic. `0` is false, everything else is true.
`(double) x`: changes the type. `sizeof(x)`: size in bytes.
`& | ^ ~ << >>`: operations on bits.
@ Types
`char` (1 byte), `short` (2), `int` (4), `long long` (8), `float` (4), `double` (8). `unsigned`: only positive.
`bool`, `true`, `false`: with `#include <stdbool.h>`.
`int32_t`, `uint8_t`, `int64_t`: exact sizes, with `#include <stdint.h>`. `size_t`: the type of sizes and indexes.
`INT_MAX`, `INT_MIN`, `DBL_MAX`: the limits, in `limits.h` and `float.h`.
`0x1F`, `017`, `'a'`, `1.5f`, `10LL`: hexadecimal, octal, character, float, long long.
`enum Color { RED, BLUE };`: names for the numbers 0, 1… `typedef unsigned char byte;`: a new name for a type.
@ Print and read
`printf("%d %s\n", n, s)`: writes; every `%` takes the next value.
`%d` int, `%u` unsigned, `%lld` long long, `%zu` size_t, `%f` double, `%e` scientific, `%c` character, `%s` string, `%p` address, `%x` hexadecimal, `%%` a percent sign.
`%5d`, `%-5d`, `%05d`, `%.2f`, `%8.2f`: at least 5 characters, on the left, with zeros, 2 decimals, both.
`scanf("%d", &n)`: reads a number; note the `&`. For a `double` use `%lf`. It returns how many values it read.
|char line[100];
|int n;
|if (fgets(line, sizeof line, stdin)) {     // a whole line
|    line[strcspn(line, "\n")] = '\0';      // without the \n
|    if (sscanf(line, "%d", &n) == 1) printf("%d\n", n);
|}
`puts(s)`: writes a string and goes on a new line. `getchar()`, `putchar(c)`: one character.
@ Conditions and loops
|if (a > b) {
|    puts("bigger");
|} else if (a == b) {
|    puts("equal");
|} else {
|    puts("smaller");
|}
--
|for (int i = 0; i < 3; i++) printf("%d ", i);
|
|int n = 3;
|while (n > 0) n--;
|do { n++; } while (n < 3);
|
|switch (n) {
|    case 1:
|    case 2: puts("few"); break;   // without break it goes on
|    default: puts("many");
|}
`cond ? x : y`: a condition inside an expression. `break`: leaves the loop. `continue`: next round.
@ Functions
|double area(double w, double h);     // prototype
|
|double area(double w, double h) {
|    return w * h;
|}
|void swap(int *a, int *b) {          // changes the originals
|    int t = *a;
|    *a = *b;
|    *b = t;
|}
The arguments are copied: to change a variable of the caller, pass its address: `swap(&x, &y)`.
`void`: returns nothing, or has no parameters. `static`: seen only in this file; inside a function, a variable that keeps its value.
`int (*f)(int, int) = add;`: a pointer to a function, called with `f(1, 2)`.
`int main(int argc, char *argv[])`: the arguments of the program; `argv[0]` is its name.
@ Arrays
`int a[5] = {1, 2, 3};`: 5 integers, the missing ones are `0`. `int a[] = {1, 2, 3};`: as many as the values.
`a[i]`: from `0` to size − 1. C doesn't check the index: outside there is a wrong result or a crash.
`sizeof a / sizeof a[0]`: how many items; it doesn't work on an array received by a function, so pass its size too.
`int m[2][3] = {{1, 2, 3}, {4, 5, 6}};`: rows and columns, read with `m[i][j]`.
`memcpy(b, a, sizeof a)`: copies an array. `=` doesn't work, and `==` compares the addresses.
|int compare(const void *x, const void *y) {
|    int a = *(const int *)x, b = *(const int *)y;
|    return (a > b) - (a < b);
|}
|void sort(int *v, size_t n) {
|    qsort(v, n, sizeof v[0], compare);
|}
@ Strings
A string is an array of `char` that ends with `'\0'`: `"abc"` takes 4 bytes.
`char s[20] = "abc";`: can be changed. `const char *s = "abc";`: can't be changed.
# `#include <string.h>` ↘
`strlen(s)`: length, without the final zero.
`strcmp(a, b)`: `0` if they are equal, otherwise negative or positive. Never `a == b`. `strncmp(a, b, n)`: only the first `n`.
`strcpy(d, s)`, `strcat(d, s)`: copy, add at the end. `d` must be big enough.
`snprintf(d, sizeof d, "%s-%d", s, n)`: writes in a string without going over its size: the safest way to build one.
`strchr(s, 'a')`, `strstr(s, "ab")`: address of the first character or piece found, or `NULL`.
`strtok(s, ",")`, then `strtok(NULL, ",")`: one piece at a time; it changes `s`.
# `#include <ctype.h>` and `<stdlib.h>` ↘
`isdigit(c)`, `isalpha(c)`, `isalnum(c)`, `isspace(c)`, `isupper(c)`: checks on a character.
`toupper(c)`, `tolower(c)`: uppercase, lowercase.
`atoi(s)`, `atof(s)`: string to number, `0` if it can't. `strtol(s, &end, 10)`: the same, with a way to see the errors.
@ Pointers and memory
`int *p = &x;`: the address of `x`. `*p`: the value there. `p->name`: short for `(*p).name`.
`NULL`: points to nothing; `*p` on it is a crash. `p + 1`: the next item, not the next byte.
`a[i]` is `*(a + i)`: the name of an array is the address of its first item.
|int *v = malloc(10 * sizeof *v);
|if (v == NULL) return 1;
|v[0] = 7;
|int *bigger = realloc(v, 20 * sizeof *v);
|if (bigger) v = bigger;
|free(v);
|v = NULL;
`malloc(n)`: `n` bytes, not cleaned. `calloc(n, size)`: cleaned with zeros. `realloc(p, n)`: changes the size. `free(p)`: gives them back, once.
`memset(p, 0, n)`, `memcpy(d, s, n)`, `memmove(d, s, n)`: fill, copy, copy when the two parts overlap.
@ Structures
|typedef struct {
|    char name[20];
|    int age;
|} Person;
|
|Person p = { .name = "Ada", .age = 36 };
|Person *q = &p;
|q->age++;                       // same as p.age++
|Person copy = p;                // copies everything
--
|typedef struct Node {           // linked list
|    int value;
|    struct Node *next;
|} Node;
|
|Node *push(Node *head, int value) {
|    Node *n = malloc(sizeof *n);
|    n->value = value;
|    n->next = head;
|    return n;
|}
`union`: its fields share the same memory, only one is valid at a time.
Two structures can't be compared with `==`: compare their fields.
@ Files
|FILE *f = fopen("a.txt", "w");
|if (f == NULL) {
|    perror("a.txt");           // says why
|    return 1;
|}
|fprintf(f, "%d\n", 42);
|fclose(f);
`"r"` reads, `"w"` writes a new file, `"a"` adds at the end, `"rb"` / `"wb"` bytes.
`fgets(s, n, f)`: a line, `NULL` at the end of the file. `fscanf(f, "%d", &n)`: values. `fgetc(f)`: a character or `EOF`.
`fputs(s, f)`, `fprintf(f, …)`: write. `fread(p, size, n, f)`, `fwrite(p, size, n, f)`: blocks of bytes.
`fseek(f, 0, SEEK_END)`, `ftell(f)`, `rewind(f)`: move, current position, back to the start.
`remove(s)`, `rename(a, b)`: delete, rename a file.
@ Numbers and other libraries
# `#include <math.h>` ↘
`sqrt(x)`, `pow(x, y)`, `fabs(x)`, `hypot(x, y)`: root, power, absolute value, hypotenuse. For integers `abs(n)`.
`floor(x)`, `ceil(x)`, `round(x)`, `trunc(x)`, `fmod(x, y)`: below, above, nearest, without decimals, remainder.
`sin(x)`, `cos(x)`, `tan(x)`, `atan2(y, x)`, `exp(x)`, `log(x)`, `log10(x)`: angles in radians, `log` is natural.
# `#include <stdlib.h>` and `<time.h>` ↘
`srand(time(NULL))` once, then `rand() % 6 + 1`: a random number from 1 to 6.
`time(NULL)`: seconds since 1970. `clock() / (double) CLOCKS_PER_SEC`: seconds used by the program.
`exit(1)`: ends the program. `assert(x > 0)`: stops it if false, with `assert.h`.
@ More files and the preprocessor
|#ifndef SHAPE_H                 // shape.h
|#define SHAPE_H
|double area(double w, double h);
|#endif
`.h` contains prototypes and types, `.c` the code. `extern int n;`: the variable is in another file.
`#define SQUARE(x) ((x) * (x))`: a macro; keep all the brackets.
`#ifdef DEBUG` … `#else` … `#endif`: compiles only one part.
`gcc main.c shape.c -o app && ./app`: compiles more files and runs. `-Wall`: shows the warnings. `-lm`: the math library.
@ Common errors
`Segmentation fault` or `memory access out of bounds`: a wrong pointer, or an index outside the array.
`undefined reference` / `undefined symbol`: the function has a prototype but its code is missing.
`implicit declaration of function`: an `#include` is missing.
`if (x = 5)` assigns instead of comparing. `;` right after `for (…)` makes an empty loop.
A returned pointer to a local variable is no longer valid: use `malloc`.
More than `INT_MAX` in an `int`: the result isn't defined.
% What to use for each type
%: Type ¦ printf ¦ scanf ¦ From a string
%- int ¦ %d ¦ %d ¦ atoi(s)
%- unsigned ¦ %u ¦ %u ¦ strtoul(s, &e, 10)
%- long long ¦ %lld ¦ %lld ¦ strtoll(s, &e, 10)
%- size_t ¦ %zu ¦ %zu ¦ strtoull(s, &e, 10)
%- float ¦ %f ¦ %f ¦ strtof(s, &e)
%- double ¦ %f ¦ %lf ¦ atof(s)
%- char ¦ %c ¦ " %c" ¦ s[0]
%- char[] ¦ %s ¦ %19s ¦ strcpy(d, s)
%- pointer ¦ %p ¦  ¦ 
"""##

    static let cpp = ##"""
= C++ | C++20 · runs in the app
@ Basics
Almost everything in the C sheet also works here, but C++ has easier ways for strings, lists and memory.
|#include <iostream>
|#include <string>
|
|int main() {
|    std::string name = "Ada";
|    std::cout << "Hello " << name << '\n';
|}
`using namespace std;`: lets you write `cout` instead of `std::cout`. Handy in small programs; here `std::` is left out.
`int x = 5;`, `auto y = 2.5;`: `auto` takes the type of the value. `const` can't be changed, `constexpr` is known while compiling.
`int x{5};`: the same, but refuses a value that doesn't fit.
`bool`, `char`, `int`, `long long`, `double`, `string`: the types used most.
`static_cast<double>(x)`: changes the type. `7 / 2` is `3`, `7 / 2.0` is `3.5`.
`int& r = x;`: a reference, another name for `x`. `nullptr`: a pointer to nothing.
`namespace math { … }`, then `math::area()`: keeps names apart.
@ Print and read
`cout << a << " " << b << endl;`: writes. `cerr`: for errors.
`cin >> n;`: reads a number or a word. `getline(cin, s);`: reads the whole line.
`while (cin >> n)`: until the values end. After `cin >>`, use `cin.ignore();` before `getline`.
`cout << fixed << setprecision(2) << x`: 2 decimals. `setw(8)`: at least 8 characters. With `#include <iomanip>`.
`format("{} is {:.2f}", name, x)`: a string with values inside, with `#include <format>`. `{:>8}` right, `{:05}` zeros, `{:x}` hexadecimal.
@ Conditions and loops
|if (a > b) cout << "bigger";
|else if (a == b) cout << "equal";
|else cout << "smaller";
--
|vector<int> v{1, 2, 3};
|for (int i = 0; i < 3; i++) cout << v[i];
|for (int x : v) cout << x;             // a copy of every item
|for (int& x : v) x *= 2;               // changes them
|for (const auto& x : v) cout << x;     // no copy, no change
--
|map<string, int> ages{{"Ada", 36}};
|for (const auto& [name, age] : ages) cout << name << age;
|if (auto it = ages.find("Bo"); it != ages.end()) cout << it->second;
`while`, `do … while`, `switch`, `break`, `continue`, `cond ? x : y`: like in C.
@ Functions
|int area(int w, int h = 1) { return w * h; }
|double area(double r) { return 3.14 * r * r; }   // same name
|
|void grow(vector<int>& v) { v.push_back(0); }    // the original
|void show(const string& s) { cout << s; }        // no copy
|
|template <typename T>
|T biggest(T a, T b) { return a > b ? a : b; }
Pass big objects as `const T&`, the ones to change as `T&`, small ones by copy.
|int limit = 10;
|auto small = [limit](int x) { return x < limit; };
|auto add = [&limit](int x) { limit += x; };
|function<int(int)> twice = [](int x) { return x * 2; };
`[=]` copies the variables around, `[&]` uses the originals, `[this]` the object.
`auto f(auto x)`: a template in short. `template <integral T>`: only integers, with `#include <concepts>`.
@ string
`s.size()`, `s.empty()`: length, is it empty.
`s[i]`, `s.at(i)`, `s.front()`, `s.back()`: a character; only `at` checks the index.
`s + t`, `s += t`, `s == t`, `s < t`: joins, adds, compares.
`s.substr(i, n)`: `n` characters from `i`. `s.find(t)`: position, or `string::npos`.
`s.replace(i, n, t)`, `s.insert(i, t)`, `s.erase(i, n)`: replace, insert, remove.
`s.starts_with(t)`, `s.ends_with(t)`: `true` or `false`.
`stoi(s)`, `stod(s)`, `stoll(s)`: string to number. Throw `invalid_argument`. `to_string(n)`: number to string.
`string(5, '*')`: 5 asterisks. `s.c_str()`: for functions of C. `R"(a\b)"`: backslashes stay as they are.
|stringstream in("one,two,three");
|string part;
|while (getline(in, part, ',')) cout << part << ' ';
@ vector and array
`vector<int> v;`, `vector<int> v{1, 2, 3};`, `vector<int> v(5, 0);`: empty, with values, five zeros.
`v.push_back(x)`, `v.pop_back()`: adds at the end, removes the last one. `v.emplace_back(a, b)`: creates it there.
`v[i]`, `v.at(i)`, `v.front()`, `v.back()`: an item; only `at` checks, and throws `out_of_range`.
`v.size()`, `v.empty()`, `v.clear()`, `v.resize(n)`, `v.reserve(n)`: size, is it empty, empty it, change size, prepare the space.
`v.insert(v.begin() + i, x)`, `v.erase(v.begin() + i)`: insert, remove at a position.
`erase(v, x)`, `erase_if(v, f)`: remove by value, by a test.
`vector<vector<int>> m(3, vector<int>(4));`: 3 rows and 4 columns, `m[i][j]`.
`array<int, 3> a{1, 2, 3};`: fixed size, known while compiling. `span<int>`: a view of a list, without copying.
@ map, set and others
`map<string, int> m;`: keys in order. `unordered_map<string, int>`: faster, without order.
`m[k] = x`, `m.at(k)`: adds or changes; reads, throws `out_of_range`. `m[k]` creates the key if it isn't there.
`m.contains(k)`, `m.count(k)`, `m.erase(k)`, `m.size()`: is it there, how many, remove, size.
`set<int> s{3, 1, 2};`: different values, in order. `s.insert(x)`, `s.contains(x)`, `s.erase(x)`.
`pair<string, int> p{"a", 1};`: `p.first`, `p.second`. `tuple<int, string, double> t;`: `get<0>(t)`, or `auto [a, b, c] = t;`.
`stack<int>`: `push`, `top`, `pop`. `queue<int>`: `push`, `front`, `pop`. `deque<int>`: fast at both ends.
`priority_queue<int>`: `top` is the biggest. `priority_queue<int, vector<int>, greater<int>>`: the smallest.
|map<char, int> counts;
|for (char c : string("banana")) counts[c]++;
`optional<int>`: a value or `nullopt`; `if (o) use(*o);`, `o.value_or(0)`. `variant<int, string>`: one of these types.
@ Algorithms
|vector<int> v{3, 1, 2};
|sort(v.begin(), v.end());                      // 1 2 3
|sort(v.begin(), v.end(), greater<int>());      // 3 2 1
|ranges::sort(v, {}, [](int x) { return -x; }); // by a key
|
|auto it = find(v.begin(), v.end(), 2);
|if (it != v.end()) cout << it - v.begin();     // position
|int sum = accumulate(v.begin(), v.end(), 0);
`count`, `count_if`, `find_if`, `any_of`, `all_of`: count and search, with a test for the ones in `_if`.
`max_element`, `min_element`: position of the biggest, of the smallest: `*max_element(v.begin(), v.end())`.
`reverse`, `fill`, `iota`, `unique`, `next_permutation`: reverse, fill, 0 1 2…, remove equal neighbours, next order.
`binary_search`, `lower_bound`: search in a sorted list.
`transform(v.begin(), v.end(), v.begin(), f)`: applies a function. `min(a, b)`, `max({a, b, c})`, `swap(a, b)`, `clamp(x, lo, hi)`.
In `<algorithm>`, but `accumulate`, `iota`, `gcd` and `lcm` are in `<numeric>`.
|auto even = [](int x) { return x % 2 == 0; };
|auto twice = [](int x) { return x * 2; };
|for (int x : views::iota(1, 7) | views::filter(even) | views::transform(twice))
|    cout << x << ' ';                          // 4 8 12
@ Classes
|class Animal {
|public:
|    explicit Animal(string name) : name(move(name)) { count++; }
|    virtual ~Animal() = default;
|    virtual string speak() const { return "..."; }
|    const string& getName() const { return name; }
|    static inline int count = 0;
|private:
|    string name;
|};
|
|class Dog : public Animal {
|public:
|    Dog(string name, int age) : Animal(move(name)), age(age) {}
|    string speak() const override { return "Woof"; }
|private:
|    int age;
|};
`public`, `protected`, `private`: everybody, this class and the ones that extend it, only this class. `struct` is a class where all is public.
`virtual`: can be replaced. `override`: replaces it. `= 0`: must be written by the ones that extend the class (abstract).
`const` after a method: doesn't change the object. `this->name`: the object itself.
A base class needs a `virtual` destructor.
|struct Point {
|    int x = 0, y = 0;
|    Point operator+(const Point& o) const { return {x + o.x, y + o.y}; }
|    auto operator<=>(const Point&) const = default;  // == < > …
|};
|ostream& operator<<(ostream& out, const Point& p) {
|    return out << p.x << ',' << p.y;
|}
|enum class Color { Red, Blue };                      // Color::Red
@ Memory
`auto p = make_unique<Dog>("Rex", 3);`: one owner, freed by itself. `p->speak()`, `*p`.
`auto p = make_shared<Dog>("Rex", 3);`: more owners, freed with the last one. `weak_ptr`: looks at it without owning it.
`move(p)`: gives it to another owner. With these, `new` and `delete` are almost never needed.
|vector<unique_ptr<string>> list;
|list.push_back(make_unique<string>("a"));
|unique_ptr<string> mine = move(list[0]);   // list[0] is empty now
@ Errors
|try {
|    throw runtime_error("broken");
|} catch (const out_of_range& e) {
|    cerr << "index: " << e.what();
|} catch (const exception& e) {
|    cerr << e.what();
|}
`invalid_argument`, `out_of_range`, `runtime_error`, `logic_error`: the ones used most, in `<stdexcept>`.
`struct MyError : runtime_error { using runtime_error::runtime_error; };`: your own error.
`noexcept`: the function throws nothing. `catch (...)`: everything.
@ Files, time, random
|ofstream out("a.txt");
|out << "first line\n" << 42 << '\n';
|out.close();
|
|ifstream in("a.txt");
|if (!in) { cerr << "can't open"; return 1; }
|string line;
|while (getline(in, line)) cout << line << '\n';
`ofstream("a.txt", ios::app)`: adds at the end. `ios::binary`: bytes.
`filesystem::exists(p)`, `create_directory(p)`, `directory_iterator(p)`: files and folders, with `<filesystem>`.
|mt19937 random(random_device{}());
|uniform_int_distribution<int> dice(1, 6);
|int n = dice(random);
|
|auto start = chrono::steady_clock::now();
|chrono::duration<double> seconds = chrono::steady_clock::now() - start;
@ Common errors
`undefined symbol` / `undefined reference`: the function is declared, but its code is missing.
`no matching function for call`: wrong number or types of the arguments.
`terminating due to uncaught exception`: an error without `catch`.
`v[i]` outside the list: a wrong result or a crash; with `v.at(i)` there is an error.
Adding to a `vector` while walking on it: its iterators and references are no longer valid.
`unsigned` is never negative: `v.size() - 1` is huge if `v` is empty.
% The main operations on containers
%: Operation ¦ vector ¦ string ¦ map ¦ set
%- Create ¦ vector<int> v{1, 2} ¦ string s = "ab" ¦ map<string, int> m¶{{"a", 1}} ¦ set<int> t{1, 2}
%- Read ¦ v[i]¶v.at(i) ¦ s[i] ¦ m[k]¶m.at(k) ¦ 
%- Add ¦ v.push_back(x) ¦ s += "c" ¦ m[k] = x ¦ t.insert(x)
%- Insert at a position ¦ v.insert(v.begin() + i, x) ¦ s.insert(i, "x") ¦  ¦ 
%- Remove ¦ v.pop_back()¶v.erase(v.begin() + i) ¦ s.erase(i, n) ¦ m.erase(k) ¦ t.erase(x)
%- Contains? ¦ ranges::find(v, x)¶!= v.end() ¦ s.find("x")¶!= string::npos ¦ m.contains(k) ¦ t.contains(x)
%- How many ¦ v.size() ¦ s.size() ¦ m.size() ¦ t.size()
%- Sort ¦ ranges::sort(v) ¦ ranges::sort(s) ¦ ~always sorted~ ¦ ~always sorted~
%- Reverse ¦ ranges::reverse(v) ¦ ranges::reverse(s) ¦  ¦ 
"""##

    static let csharp = ##"""
= C# | 14 · .NET 10 · runs in the app
@ Basics
|string name = "Ada";
|Console.WriteLine($"Hello {name}");
A file can start directly with the code. In bigger programs it goes in `static void Main(string[] args)`.
`// comment`, `/* comment */`: until the end of the line, on more lines. `/// <summary>` documents a method.
`int x = 5;`, `var y = 2.5;`: `var` takes the type of the value. `const` can't be changed.
`using System.Text;`: takes a namespace. The ones used most are already there.
`Console.WriteLine(x)`, `Console.Write(x)`: write with and without a new line. `Console.ReadLine()`: reads a line, `null` at the end.
`+ - * /`, `%`, `x += 1`, `x++`: `7 / 2` is `3`, `7 / 2.0` is `3.5`.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic. `==` also works for the text of strings.
@ Types
`int`, `long`, `short`, `byte`, `uint`: integers. `double`, `float` (`1.5f`), `decimal` (`1.5m`, exact, for money): decimals.
`bool`, `char` (`'a'`), `string`, `object`: true or false, character, text, anything.
`int.Parse(s)`, `double.Parse(s, CultureInfo.InvariantCulture)`: string to number. Throw `FormatException`.
`if (int.TryParse(s, out int n))`: tries, without errors. `Convert.ToInt32(x)`: from other types; rounds.
`(int)3.9`: `3`, cuts the decimals. `x.ToString()`: to string. `int.MaxValue`: the limit.
`(string name, int age) p = ("Ada", 36);`: a tuple, `p.name`; `var (n, a) = p;` takes it apart.
# Missing values
`string? s`, `int? n`: can be `null`. `n.HasValue`, `n.Value`: is it there, the value.
`s?.Length`: `null` if `s` is `null`. `s ?? "none"`: a default. `s ??= "x"`: gives a value only if it is `null`.
`s!`: “it isn't null”, for the compiler.
@ Conditions and loops
|if (a > b) Console.WriteLine("bigger");
|else if (a == b) Console.WriteLine("equal");
|else Console.WriteLine("smaller");
--
|for (int i = 0; i < 3; i++) Console.WriteLine(i);
|foreach (var s in new[] { "a", "b" }) Console.WriteLine(s);
|foreach (var (i, s) in new[] { "a", "b" }.Index())
|    Console.WriteLine($"{i} {s}");
|
|int n = 3;
|while (n > 0) n--;
|do { n++; } while (n < 3);
`cond ? x : y`: a condition inside an expression. `break`: leaves the loop. `continue`: next round.
|object x = 42;
|string text = x switch {
|    0 => "zero",
|    int k and > 10 => $"big {k}",
|    int => "number",
|    string { Length: > 3 } s => s,
|    null => "nothing",
|    _ => "other"
|};
`x is string s`, `x is not null`, `n is >= 1 and <= 6`: checks with a pattern.
`switch (x) { case 1: …; break; default: …; break; }`: the longer way.
@ Methods
|int Area(int w, int h = 1) => w * h;
|int Sum(params int[] values) => values.Sum();
|
|void Swap(ref int a, ref int b) => (a, b) = (b, a);
|bool Half(int n, out int half) {
|    half = n / 2;
|    return n % 2 == 0;
|}
|Area(3);
|Area(h: 2, w: 3);              // with the names
|Half(8, out int four);
`ref`: works on the variable of the caller. `out`: gives back one more value. `in`: read only.
`T First<T>(List<T> l) => l[0];`: for any type. `where T : IComparable<T>`: only the types that can be compared.
@ string
`s.Length`, `s[i]`, `s[^1]`, `s[1..3]`: length, a character, the last one, a piece.
`s.Substring(i, n)`: `n` characters from `i`. `s.Contains(t)`, `s.StartsWith(t)`, `s.EndsWith(t)`.
`s.IndexOf(t)`, `s.LastIndexOf(t)`: position, or `-1`.
`s.ToUpper()`, `s.ToLower()`, `s.Trim()`, `s.Replace(a, b)`: a new string; the first one doesn't change.
`s.Split(',')`: array. `string.Join(", ", list)`: the opposite.
`s.PadLeft(5, '0')`, `s.PadRight(5)`: fills up to 5 characters. `new string('*', 5)`: 5 asterisks.
`string.IsNullOrEmpty(s)`, `string.IsNullOrWhiteSpace(s)`: missing or empty.
`char.IsDigit(c)`, `char.IsLetter(c)`, `char.ToUpper(c)`: checks and changes of a character.
`$"{x:F2}"`, `{n:N0}`, `{x:P1}`, `{n:D5}`, `{n:X}`, `{s,10}`, `{s,-10}`: 2 decimals, thousands, percentage, zeros, hexadecimal, right, left.
`@"C:\a"`: backslashes stay as they are. `"""` … `"""`: more lines, with quotes inside.
|var b = new StringBuilder();
|for (int i = 0; i < 3; i++) b.Append(i).Append(' ');
|b.AppendLine("end").Insert(0, "> ");
|string result = b.ToString();
@ Lists, dictionaries and sets
`int[] a = [1, 2, 3];`, `new int[5]`: an array, five zeros. `a.Length`, `Array.Sort(a)`, `Array.IndexOf(a, x)`.
`int[,] m = new int[3, 4];`: rows and columns, `m[i, j]`. `int[][]`: rows of different length.
`List<int> l = [1, 2, 3];`: a list. `[..a, ..b]`: a new one from two.
`l.Add(x)`, `l.AddRange(m)`, `l.Insert(i, x)`: add at the end, all of another one, at a position.
`l[i]`, `l[^1]`, `l.Count`: an item, the last one, how many. Outside: `ArgumentOutOfRangeException`.
`l.Remove(x)`, `l.RemoveAt(i)`, `l.RemoveAll(x => x < 0)`, `l.Clear()`: remove by value, by position, by a test, all.
`l.Contains(x)`, `l.IndexOf(x)`, `l.Sort()`, `l.Reverse()`: is it there, where, sort, reverse.
# `Dictionary` ↘
`var d = new Dictionary<string, int> { ["a"] = 1 };`: with values. `SortedDictionary`: sorted keys.
`d[k] = x`, `d[k]`: adds or changes; reads, throws `KeyNotFoundException`.
`d.TryGetValue(k, out var x)`, `d.GetValueOrDefault(k)`: read without errors.
`d.ContainsKey(k)`, `d.Remove(k)`, `d.Count`, `d.Keys`, `d.Values`: is it there, remove, how many, keys, values.
|var counts = new Dictionary<char, int>();
|foreach (char c in "banana")
|    counts[c] = counts.GetValueOrDefault(c) + 1;
|foreach (var (key, value) in counts)
|    Console.WriteLine($"{key} {value}");
# Others
`HashSet<int> s = [1, 2];`: `Add`, `Remove`, `Contains`, `UnionWith(t)`, `IntersectWith(t)`, `ExceptWith(t)`.
`Stack<int>`: `Push`, `Pop`, `Peek`. `Queue<int>`: `Enqueue`, `Dequeue`, `Peek`. `PriorityQueue<string, int>`: the lowest number first.
@ LINQ
|string[] names = ["Ada", "Bo", "Cleo"];
|var result = names
|    .Where(n => n.Length > 2)
|    .Select(n => n.ToUpper())
|    .OrderByDescending(n => n)
|    .ToList();
|
|var groups = names.GroupBy(n => n.Length);
|foreach (var g in groups)
|    Console.WriteLine($"{g.Key}: {string.Join(" ", g)}");
`.First()`, `.FirstOrDefault(f)`, `.Last()`, `.Single()`: first, first or default, last, the only one.
`.Any(f)`, `.All(f)`, `.Count(f)`, `.Contains(x)`: at least one, all, how many, is it there.
`.Sum(f)`, `.Average(f)`, `.Min()`, `.Max()`, `.MaxBy(f)`, `.Aggregate((a, b) => a + b)`: one value from all.
`.OrderBy(f).ThenBy(g)`, `.Reverse()`, `.Distinct()`, `.Take(n)`, `.Skip(n)`: sort, reverse, no duplicates, first, after.
`.SelectMany(f)`, `.Zip(b)`, `.ToDictionary(k, v)`, `.ToArray()`: one list from many, pairs, convert.
`Enumerable.Range(1, 5)`: 1 2 3 4 5. The work is done only when the result is used.
@ Classes
|var d = new Dog("Rex", 3) { Nick = "R" };
|Console.WriteLine(d.Speak());
|
|class Animal(string name) {           // parameters of the class
|    public string Name { get; } = name;
|    public string? Nick { get; set; }
|    public static int Count { get; private set; }
|    public virtual string Speak() => "...";
|    public override string ToString() => Name;
|}
|class Dog : Animal {
|    private readonly int age;
|    public Dog(string name, int age) : base(name) {
|        this.age = age;
|    }
|    public override string Speak() => $"Woof, {age}";
|}
`public`, `internal`, `protected`, `private`: everybody, this project, the children, only this class.
`{ get; set; }`: a property. `init`: given only when the object is created. `required`: must be given.
`abstract`: to be written by the children. `sealed`: can't be extended. `static class`: only static methods.
|interface IShape { double Area(); }
|record Circle(double Radius) : IShape {
|    public double Area() => Math.PI * Radius * Radius;
|}
|struct Point { public int X, Y; }     // copied, not shared
|enum Color { Red, Green = 5, Blue }
`record`: `==` compares the values, and `ToString` is ready. `c with { Radius = 2 }`: a changed copy.
`Color.Red.ToString()`, `Enum.Parse<Color>("Red")`, `Enum.GetValues<Color>()`: to text, from text, all.
`public static Point operator +(Point a, Point b)`: what `+` does.
`static int Words(this string s)`: in a static class, a new method for `string`.
@ Functions as values
`x => x * 2`, `(a, b) => a + b`, `() => { … }`: small functions.
`Func<int, string>`: takes an `int` and returns a `string`. `Action<int>`: returns nothing. `Predicate<int>`: returns `bool`.
`event Action? Changed;`, `Changed?.Invoke();`, `o.Changed += () => …;`: an event, how to raise it, how to listen.
|IEnumerable<int> Countdown(int n) {
|    while (n > 0) yield return n--;
|}
|Console.WriteLine(string.Join(" ", Countdown(3)));   // 3 2 1
@ Errors
|try {
|    int.Parse("x");
|} catch (FormatException e) {
|    Console.WriteLine(e.Message);
|} catch (Exception e) when (e.Message.Length > 0) {
|    Console.WriteLine("other");
|} finally {
|    Console.WriteLine("always");
|}
`throw new ArgumentException("message")`: raises an error. `throw;` in `catch`: raises the same one again.
`class MyException(string m) : Exception(m);`: your own error.
`NullReferenceException`: a method called on `null`. `IndexOutOfRangeException`: outside the array.
`InvalidOperationException`: `First()` on an empty list, or a list changed while walking on it.
`InvalidCastException`: wrong type. `DivideByZeroException`: only with integers.
`CS0103`: the name doesn't exist. `CS0029`: a type can't become another one. `CS8602`: it may be `null`.
@ Async
|async Task<int> LoadAsync() {
|    await Task.Delay(10);
|    return 42;
|}
|int n = await LoadAsync();
|int[] all = await Task.WhenAll(LoadAsync(), LoadAsync());
`Task`: a result that will arrive. `await`: waits without blocking. `Task.WhenAny(a, b)`: the first that ends.
@ Files and JSON
|File.WriteAllText("a.txt", "first\nsecond\n");
|string all = File.ReadAllText("a.txt");
|foreach (var line in File.ReadLines("a.txt"))
|    Console.WriteLine(line);
|
|using (var w = new StreamWriter("a.txt", append: true)) {
|    w.WriteLine("third");           // closed by using
|}
`File.Exists(p)`, `File.Delete(p)`, `Directory.GetFiles(p)`, `Path.Combine(a, b)`, `Path.GetExtension(p)`.
`JsonSerializer.Serialize(x)`, `JsonSerializer.Deserialize<T>(s)`: to and from JSON, with `System.Text.Json`.
@ Numbers, dates, text patterns
`Math.Abs`, `Math.Max`, `Math.Pow`, `Math.Sqrt`, `Math.Round(x, 2)`, `Math.Floor`, `Math.Ceiling`, `Math.PI`.
`Random.Shared.Next(1, 7)`: a number from 1 to 6. `Random.Shared.NextDouble()`: a decimal in [0, 1).
`DateTime.Now`, `new DateTime(2026, 12, 25)`, `d.AddDays(7)`, `d.DayOfWeek`, `d.ToString("dd/MM/yyyy")`.
`(a - b).TotalDays`: days between two dates. `Stopwatch.StartNew()`: measures the time, in `System.Diagnostics`.
`Regex.IsMatch(s, @"\d+")`, `Regex.Replace(s, @"\s+", " ")`, `Regex.Matches(s, p)`: patterns, with `System.Text.RegularExpressions`.
% The main operations on containers
%: Operation ¦ Array ¦ List ¦ Dictionary ¦ HashSet
%- Create ¦ int[] a = [1, 2]; ¦ List<int> l = [1, 2]; ¦ new Dictionary<string, int>() ¦ HashSet<int> s = [1, 2];
%- How many ¦ a.Length ¦ l.Count ¦ d.Count ¦ s.Count
%- Read ¦ a[i]¶a[^1] ¦ l[i]¶l[^1] ¦ d[k]¶d.TryGetValue(k, out var x) ¦ 
%- Change ¦ a[i] = x ¦ l[i] = x ¦ d[k] = x ¦ 
%- Add ¦  ¦ l.Add(x)¶l.Insert(i, x) ¦ d[k] = x¶d.TryAdd(k, x) ¦ s.Add(x)
%- Remove ¦  ¦ l.Remove(x)¶l.RemoveAt(i) ¦ d.Remove(k) ¦ s.Remove(x)
%- Contains? ¦ a.Contains(x) ¦ l.Contains(x) ¦ d.ContainsKey(k)¶d.ContainsValue(x) ¦ s.Contains(x)
%- Sort ¦ Array.Sort(a) ¦ l.Sort() ¦ d.OrderBy(p => p.Key) ¦ s.Order()
%- Reverse ¦ Array.Reverse(a) ¦ l.Reverse() ¦  ¦ 
%- Join two ¦ [..a, ..b] ¦ l.AddRange(m) ¦  ¦ s.UnionWith(t)
"""##

    static let css = ##"""
= CSS | · runs in the app with HTML
@ How it is written
|/* comment */
|p {
|  color: navy;
|  margin: 0 auto;
|}
`<link rel="stylesheet" href="style.css">`: the best way to use it. Also `<style>` in the page and `style="…"` on an element.
`@import "other.css"`: takes another file. A declaration with a mistake is ignored, the others still work.
@ Selectors
`p`, `.box`, `#menu`, `*`: every `<p>`, the class, the id, everything.
`h1, h2`: one or the other. `p.big`: a `<p>` with that class.
`nav a`: inside, at any depth. `nav > a`: only directly inside. `h2 + p`: right after. `h2 ~ p`: all the ones after.
`[type="text"]`, `[href^="https"]`, `[href$=".pdf"]`, `[class*="col"]`: by attribute: equal, starts, ends, contains.
`:is(h1, h2) a`: short for `h1 a, h2 a`. `:not(.on)`: without that class. `:has(img)`: that contains an image.
# States and positions
`:hover`, `:active`, `:focus`, `:focus-visible`: under the pointer, pressed, selected, selected with the keyboard.
`:first-child`, `:last-child`, `:nth-child(2n)`, `:nth-child(odd)`: position among the brothers.
`:checked`, `:disabled`, `:required`, `:invalid`, `:empty`: state of fields and elements.
`:root`: the whole page, where variables are written.
`::before`, `::after`: add content, with `content: "→"`. `::placeholder`, `::selection`, `::first-letter`: parts of an element.
# Nesting
|.card {
|  padding: 1rem;
|  &:hover { background: #eee; }
|  h2 { margin: 0; }
|  @media (width < 600px) { padding: 0.5rem; }
|}
@ Which rule wins
From weak to strong: element (`p`), class, attribute and state (`.box`, `:hover`), id (`#menu`), `style="…"`. If they are equal, the last one wins.
`!important`: wins over everything; keep it for rare cases.
`:where(.box)`: counts as nothing. `@layer base, theme;`: the layers written later win.
`color`, `font` and the text are inherited by the elements inside; `margin`, `border`, `background` aren't.
`inherit`, `initial`, `unset`: like the parent, the start value, one or the other.
@ Units and values
`px`: pixel. `rem`: size of the text of the page (16px). `em`: size of the text of the element.
`%`: of the parent. `vw`, `vh`: 1% of the width and of the height of the window. `dvh`: without the bars of the phone.
`ch`: width of a zero, `max-width: 65ch` for text easy to read. `fr`: a part of the free space, in grid.
`calc(100% - 2rem)`, `min(100%, 600px)`, `max(1rem, 2vw)`, `clamp(1rem, 4vw, 2rem)`: calculations; `clamp` is minimum, preferred, maximum.
# Colors
`red`, `#f00`, `#ff000080`, `rgb(255 0 0 / 50%)`, `hsl(0 100% 50%)`, `oklch(63% 0.26 29)`: the same red (two are half transparent).
`transparent`, `currentColor`: nothing, the color of the text. `color-mix(in srgb, red, white 30%)`: a mix.
# Variables
|:root { --main: #0a84ff; }
|.button { background: var(--main, blue); }
|.dark { --main: #5ac8fa; }     /* changes it inside .dark */
@ The box
From inside: content, `padding`, `border`, `margin`.
`box-sizing: border-box`: `width` also counts padding and border. Usually set for `*`.
`margin: 1px 2px 3px 4px`: top, right, bottom, left. `1px 2px`: vertical, horizontal. `margin-inline`, `margin-block`: left and right, top and bottom.
`margin: 0 auto`: centers a block that has a width.
The vertical margins of two blocks merge: the bigger one counts.
`width`, `max-width`, `min-height`, `aspect-ratio: 16 / 9`: sizes.
`border: 1px solid #ccc`, `border-radius: 8px`, `outline`: border, round corners, line outside that takes no space.
`overflow: hidden | auto | scroll`: what to do with what doesn't fit.
@ Text
`font-family: system-ui, sans-serif`: the first font that exists. `font-size`, `font-weight: 400 | 700`, `font-style: italic`.
`line-height: 1.5`: space between the lines, without unit.
`text-align: left | center | right | justify`, `text-decoration: underline`, `text-transform: uppercase`, `letter-spacing`.
`white-space: nowrap`: on one line. `overflow-wrap: anywhere`: breaks long words. `text-wrap: balance`: titles with lines of similar length.
|.cut {
|  overflow: hidden;
|  white-space: nowrap;
|  text-overflow: ellipsis;       /* ends with … */
|}
|@font-face {
|  font-family: "Mine";
|  src: url("mine.woff2") format("woff2");
|}
@ Background and effects
`background: url("a.jpg") center / cover no-repeat`: an image that fills the box. `contain`: the whole image inside.
`linear-gradient(to right, red, blue)`, `radial-gradient(circle, red, blue)`: shades, used as an image.
`box-shadow: 0 2px 8px rgb(0 0 0 / 20%)`: right, down, blur, color. `text-shadow`: for the text.
`opacity: 0.5`: half transparent. `filter: blur(4px)`: on the element. `backdrop-filter: blur(10px)`: on what is behind it.
`object-fit: cover`: an image that fills its box without being stretched.
@ Display and position
`display: block | inline | inline-block | flex | grid | none`: how it takes its space. `none` removes it, `visibility: hidden` leaves the space.
`position: relative`: moves from its place, and is the reference for the ones inside.
`position: absolute`: placed inside the nearest parent with a position. `fixed`: in the window. `sticky`: stops at `top` while scrolling.
`top`, `right`, `bottom`, `left`, `inset: 0`: distance from the sides; `inset` is all four.
`z-index: 10`: over or under; works only with a `position`, or in flex and grid.
@ Flex: in a row or in a column
|.bar {
|  display: flex;
|  justify-content: space-between;  /* along the row */
|  align-items: center;             /* across the row */
|  gap: 1rem;
|  flex-wrap: wrap;                 /* goes on a new line */
|}
|.bar .main { flex: 1; }           /* takes the free space */
`flex-direction: row | column`: horizontal, vertical.
`justify-content: flex-start | center | flex-end | space-between | space-around | space-evenly`.
`align-items: stretch | center | flex-start | flex-end | baseline`. `align-self`: for one element only.
`flex: 1 1 200px`: how much it grows, how much it shrinks, first size. `margin-left: auto`: pushes it to the right.
@ Grid: rows and columns
|.page {
|  display: grid;
|  grid-template-columns: 200px 1fr;
|  grid-template-areas:
|    "top  top"
|    "menu main";
|  gap: 1rem;
|}
|.page header { grid-area: top; }
|.cards {
|  display: grid;
|  grid-template-columns: repeat(auto-fill, minmax(200px, 1fr));
|}
`repeat(3, 1fr)`: three equal columns. `minmax(200px, 1fr)`: at least 200px.
`grid-column: 1 / 3` or `span 2`: takes two columns. `grid-row`: the same for rows. `1 / -1`: from the first to the last.
`place-items: center`: centers what is in every cell.
@ Screen size and theme
|@media (width >= 800px) { .menu { display: flex; } }
|@media (prefers-color-scheme: dark) { body { background: #111; } }
|@media (prefers-reduced-motion: reduce) { * { animation: none; } }
|@media print { nav { display: none; } }
|
|.card { container-type: inline-size; }
|@container (width > 400px) { .card h2 { font-size: 2rem; } }
`color-scheme: light dark`: fields and bars follow the theme. `light-dark(white, black)`: one color for each theme.
`@supports (display: grid) { … }`: only if the browser knows it.
@ Movement
`transition: background 0.2s ease, transform 0.2s`: changes slowly instead of all at once.
`transform: translate(10px, 0) rotate(45deg) scale(1.2)`: moves, turns, resizes, without moving the others.
|@keyframes pulse {
|  from { opacity: 1; }
|  50%  { opacity: 0.4; }
|  to   { opacity: 1; }
|}
|.dot { animation: pulse 1s ease-in-out infinite; }
`animation`: name, duration, `linear | ease | ease-in-out`, delay, `infinite`, `alternate`, `forwards` (keeps the last state).
`transform` and `opacity` are the smoothest to animate.
@ Others
`cursor: pointer`, `pointer-events: none`, `user-select: none`: hand, ignores the pointer, the text can't be selected.
`list-style: none`: a list without dots. `border-collapse: collapse`: a table with single lines.
`scroll-behavior: smooth`, `scroll-snap-type: x mandatory`: scrolls slowly, stops on the elements.
`accent-color: #0a84ff`: the color of checkboxes and sliders.
% How to do it
%: What ¦ Code ¦ Where
%- Center everything ¦ display: grid;¶place-items: center; ¦ ~the parent~
%- Center in a row ¦ display: flex;¶justify-content: center; ¦ ~the parent~
%- Center a block ¦ margin: 0 auto;¶max-width: 60rem; ¦ ~the block~
%- Push to the right ¦ margin-left: auto; ¦ ~the element in flex~
%- Equal columns ¦ grid-template-columns:¶repeat(3, 1fr); ¦ ~the parent~
%- As high as the window ¦ min-height: 100dvh; ¦ ~the element~
%- Fixed at the top ¦ position: sticky;¶top: 0; ¦ ~the bar~
%- Over everything ¦ position: fixed;¶inset: 0; ¦ ~the element~
%- Image not stretched ¦ width: 100%;¶height: auto; ¦ ~the image~
%- Circle ¦ border-radius: 50%;¶aspect-ratio: 1; ¦ ~the element~
"""##

    static let go = ##"""
= Go | 1.26 · runs in the app
@ Basics
|package main
|
|import "fmt"
|
|func main() {
|    name := "Ada"
|    fmt.Println("Hello", name)
|}
`// comment`, `/* comment */`: until the end of the line, on more lines. No `;` at the end of the lines.
`x := 5`: creates a variable with the type of the value, only inside functions. `var x int`: with the type; without a value it is `0`, `""`, `false` or `nil`.
`const Max = 10`: can't be changed. `a, b = b, a`: swaps.
A variable or an `import` that isn't used is an error. `_` throws a value away: `_, err := f()`.
A name with a capital letter can be used by other packages, one with a small letter can't.
`+ - * /`, `%`, `x += 1`, `x++`: `7 / 2` is `3`, `7.0 / 2` is `3.5`.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic.
@ Types
`int`, `int64`, `uint8`, `float64`, `bool`, `string`: the ones used most. `byte` is `uint8`, `rune` is a Unicode character.
`float64(x)`, `int(y)`: conversions, always written: there are no automatic ones. `int(3.9)` cuts the decimals.
`any`: any type. `x.(string)`: takes the value out; `s, ok := x.(string)` without the risk of a panic.
`nil`: nothing, for pointers, slices, maps, functions, channels, interfaces and errors.
`type Celsius float64`: a new type.
`const ( Red = iota; Green; Blue )`: 0, 1, 2.
@ Print and read
`fmt.Println(a, b)`, `fmt.Print(a)`: write with spaces and a new line, without.
`fmt.Printf("%d %s\n", n, s)`: with a format. `fmt.Sprintf(…)`: the same, as a string.
`%v` any value, `%+v` with the names of the fields, `%#v` as in code, `%T` type, `%d` integer, `%.2f` decimals, `%s` string, `%q` in quotes, `%x` hexadecimal, `%5d`, `%-5d`, `%05d` width.
`fmt.Scan(&n, &s)`: reads values separated by spaces or new lines.
|in := bufio.NewScanner(os.Stdin)
|for in.Scan() {
|    line := in.Text()
|    fmt.Println(line)
|}
@ Conditions and loops
|if a > b {
|    fmt.Println("bigger")
|} else if a == b {
|    fmt.Println("equal")
|} else {
|    fmt.Println("smaller")
|}
--
|for i := 0; i < 3; i++ {
|    fmt.Println(i)
|}
|for i := range 3 {                  // 0 1 2
|    fmt.Println(i)
|}
|for i, s := range []string{"a", "b"} {
|    fmt.Println(i, s)
|}
|n := 3
|for n > 0 {                         // like while
|    n--
|}
`for { … }`: without end. `break`: leaves the loop. `continue`: next round. `break outer`: leaves the loop with the label `outer:`.
`if v, err := f(); err != nil { … }`: a variable only for the `if`.
|switch day := "sat"; day {
|case "sat", "sun":
|    fmt.Println("weekend")          // no break needed
|default:
|    fmt.Println("work")
|}
|switch {                            // instead of many if
|case 5 > 3:
|    fmt.Println("yes")
|}
@ Functions
|func area(w, h float64) float64 {
|    return w * h
|}
|func divide(a, b int) (int, error) {
|    if b == 0 {
|        return 0, errors.New("division by zero")
|    }
|    return a / b, nil
|}
|func sum(values ...int) (total int) {
|    for _, v := range values {
|        total += v
|    }
|    return                              // returns total
|}
`sum(list...)`: passes the items of a slice. `f := func(x int) int { return x * 2 }`: a function in a variable.
`defer f.Close()`: runs at the end of the function; the last one written runs first.
|func biggest[T cmp.Ordered](a, b T) T {     // for any type
|    if a > b {
|        return a
|    }
|    return b
|}
|func apply[T, U any](list []T, f func(T) U) []U {
|    var out []U
|    for _, x := range list {
|        out = append(out, f(x))
|    }
|    return out
|}
@ Strings
A string is made of bytes: `len(s)` counts them, `s[i]` is a byte. `for i, r := range s` walks on the characters.
`ˋtextˋ`: on more lines, with the backslashes as they are. `s[1:3]`: a piece. `a + b`: joins.
`[]rune(s)`, `[]byte(s)`, `string(runes)`: conversions. `utf8.RuneCountInString(s)`: how many characters.
# `import "strings"` ↘
`strings.Contains(s, t)`, `HasPrefix(s, t)`, `HasSuffix(s, t)`: contains, starts, ends.
`strings.Index(s, t)`, `strings.Count(s, t)`: position (or `-1`), how many.
`strings.Split(s, ",")`, `strings.Fields(s)`, `strings.Join(list, ", ")`: pieces, words, joined.
`strings.Replace(s, a, b, 1)`, `strings.ReplaceAll(s, a, b)`: the first one, all.
`strings.ToUpper(s)`, `ToLower(s)`, `TrimSpace(s)`, `Trim(s, "-")`, `TrimPrefix(s, t)`, `Repeat(s, n)`.
`before, after, ok := strings.Cut(s, "=")`: divides in two at the first `=`.
|var b strings.Builder
|for i := range 3 {
|    fmt.Fprintf(&b, "%d ", i)
|}
|b.WriteString("end")
|text := b.String()
# `import "strconv"` ↘
`strconv.Atoi(s)`: string to `int`, with an error. `strconv.Itoa(n)`: `int` to string.
`strconv.ParseFloat(s, 64)`, `strconv.ParseBool(s)`, `strconv.FormatInt(n, 2)`: decimals, `true` / `false`, in base 2.
@ Arrays and slices
`[3]int{1, 2, 3}`: array, the size is part of the type. `[]int{1, 2, 3}`: slice, a list that can grow.
`make([]int, 5)`: five zeros. `make([]int, 0, 100)`: empty, with space for 100.
`s = append(s, x, y)`: adds at the end; the result must be assigned. `append(a, b...)`: joins two.
`len(s)`, `cap(s)`, `s[i]`, `s[len(s)-1]`: how many, space, an item, the last one. Outside: panic.
`s[i:j]`, `s[:j]`, `s[i:]`: a piece that shares the same items. `slices.Clone(s)`: a real copy.
`copy(to, from)`: copies the items. `clear(m)`: empties a map.
`[][]int`: rows and columns: create each row with `make`.
# `import "slices"` ↘
`slices.Sort(s)`, `slices.Reverse(s)`, `slices.Max(s)`, `slices.Min(s)`: sort, reverse, biggest, smallest.
`slices.Contains(s, x)`, `slices.Index(s, x)`, `slices.BinarySearch(s, x)`: is it there, where, search in a sorted one.
`slices.Insert(s, i, x)`, `slices.Delete(s, i, j)`, `slices.Equal(a, b)`: insert, remove from `i` to `j`, compare.
|type Person struct { Name string; Age int }
|people := []Person{{"Ada", 36}, {"Bo", 20}}
|slices.SortFunc(people, func(a, b Person) int {
|    return cmp.Compare(a.Age, b.Age)
|})
@ Maps
`map[string]int{"Ada": 36}`, `make(map[string]int)`: with values, empty. A `nil` map can't be written.
`m[k] = v`, `m[k]`: adds or changes; reads, zero if the key isn't there.
`v, ok := m[k]`: `ok` says if it is there. `delete(m, k)`: removes. `len(m)`: how many.
|counts := map[rune]int{}
|for _, r := range "banana" {
|    counts[r]++
|}
|for _, k := range slices.Sorted(maps.Keys(counts)) {
|    fmt.Println(string(k), counts[k])
|}
`for k, v := range m`: the order changes every time. A set is a `map[string]bool` or a `map[string]struct{}`.
@ Pointers and structs
`p := &x`, `*p`: the address of `x`, the value there. `new(int)`: address of a new `0`. There is no arithmetic on pointers.
|type Animal struct {
|    Name string
|    age  int
|}
|func NewAnimal(name string) *Animal {
|    return &Animal{Name: name}
|}
|func (a *Animal) Grow()       { a.age++ }      // changes it
|func (a Animal) Speak() string { return "..." } // on a copy
|
|type Dog struct {
|    Animal                              // has its fields and methods
|    Breed string
|}
|func (d Dog) Speak() string { return "Woof " + d.Name }
Structs are copied when they are assigned or passed: use a pointer to share them. `==` compares all the fields.
@ Interfaces
|type Shape interface {
|    Area() float64
|}
|type Square struct{ Side float64 }
|
|func (s Square) Area() float64   { return s.Side * s.Side }
|func (s Square) String() string { return fmt.Sprint("side ", s.Side) }
|
|func describe(x any) string {
|    switch v := x.(type) {
|    case int:
|        return "int"
|    case Shape:
|        return fmt.Sprint(v.Area())
|    default:
|        return fmt.Sprintf("%T", v)
|    }
|}
A type has an interface when it has all its methods: nothing else to write. `String() string`: used by `fmt`.
@ Errors
|n, err := strconv.Atoi("x")
|if err != nil {
|    fmt.Println("not a number:", err)
|}
`errors.New("message")`, `fmt.Errorf("reading %s: %w", name, err)`: create an error; `%w` keeps the first one inside.
`errors.Is(err, ErrNotFound)`, `errors.As(err, &target)`: is it that one, take it out by type.
`var ErrNotFound = errors.New("not found")`: an error to compare. A type with `Error() string` is an error too.
`panic("message")`: stops everything. `recover()`, in a function called with `defer`, takes back control.
# Common errors
`declared and not used`, `imported and not used`: remove it.
`index out of range`: outside the slice. `nil pointer dereference`: a field of a `nil` pointer.
`assignment to entry in nil map`: create it with `make`.
`all goroutines are asleep - deadlock!`: everybody waits on a channel.
`cannot use x (variable of type T) as U value`: write the conversion.
@ Goroutines and channels
|results := make(chan int)
|for i := range 3 {
|    go func() { results <- i * i }()    // at the same time
|}
|total := 0
|for range 3 {
|    total += <-results
|}
--
|
|var wg sync.WaitGroup
|for i := range 3 {
|    wg.Go(func() { fmt.Println(i) })
|}
|wg.Wait()                             // until they all end
`make(chan int, 5)`: with space for 5 values. `ch <- x`, `x := <-ch`: send, receive. `close(ch)`: no more values. `for x := range ch`: until it is closed.
|a, b := make(chan int, 1), make(chan int)
|a <- 1
|select {                               // the first that is ready
|case x := <-a:
|    fmt.Println(x)
|case <-b:
|case <-time.After(time.Second):
|    fmt.Println("too late")
|}
`var mu sync.Mutex`: `mu.Lock()`, `mu.Unlock()` around data used by more goroutines.
`context.WithTimeout(ctx, time.Second)`: a limit of time to pass to other functions.
@ Files and JSON
|err := os.WriteFile("a.txt", []byte("first\nsecond\n"), 0o644)
|data, err := os.ReadFile("a.txt")
|if err != nil {
|    log.Fatal(err)
|}
|fmt.Print(string(data))
`os.Open(p)`, `os.Create(p)`: open to read, to write; then `defer f.Close()`. `bufio.NewScanner(f)`: line by line.
`os.Remove(p)`, `os.MkdirAll(p, 0o755)`, `os.ReadDir(p)`, `filepath.Join(a, b)`: delete, create folders, list, join.
`os.Args`, `os.Exit(1)`: the arguments, ends the program.
|type User struct {
|    Name string ˋjson:"name"ˋ
|    Age  int    ˋjson:"age,omitempty"ˋ
|}
|data, _ := json.Marshal(User{Name: "Ada"})   // {"name":"Ada"}
|var u User
|err := json.Unmarshal(data, &u)
Only the fields with a capital letter go in the JSON.
@ Numbers, time, tests
`math.Sqrt`, `math.Pow`, `math.Abs`, `math.Floor`, `math.Round`, `math.MaxInt`, `math.Pi`; `min(a, b)`, `max(a, b)` are always there.
`rand.IntN(6) + 1`: a number from 1 to 6, with `math/rand/v2`.
`time.Now()`, `time.Since(start)`, `time.Sleep(100 * time.Millisecond)`: now, how long, wait.
`t.Format("02/01/2006 15:04")`: a date to text; the model is always 2 January 2006, 15:04.
|func TestArea(t *testing.T) {          // in a file _test.go
|    if got := area(2, 3); got != 6 {
|        t.Errorf("area = %v, want 6", got)
|    }
|}
`go run main.go`, `go run .`, `go test`, `gofmt -w main.go`: run a file, the folder, the tests, tidy the code.
% The main operations on containers
%: Operation ¦ string ¦ slice ¦ map
%- Create ¦ s := "abc" ¦ s := []int{1, 2} ¦ m := map[string]int{"a": 1}
%- Create empty ¦ "" ¦ var s []int¶make([]int, 0) ¦ make(map[string]int)
%- How many ¦ len(s)  (bytes) ¦ len(s) ¦ len(m)
%- Read ¦ s[i]¶[]rune(s)[i] ¦ s[i] ¦ m[k]¶v, ok := m[k]
%- Change ¦  ¦ s[i] = x ¦ m[k] = x
%- Add ¦ s += "d" ¦ s = append(s, x)¶s = slices.Insert(s, i, x) ¦ m[k] = x
%- Remove ¦  ¦ s = slices.Delete(s, i, i+1) ¦ delete(m, k)
%- Contains? ¦ strings.Contains(s, t) ¦ slices.Contains(s, x) ¦ _, ok := m[k]
%- Find the position ¦ strings.Index(s, t) ¦ slices.Index(s, x) ¦ 
%- Join two ¦ a + b ¦ append(a, b...)¶slices.Concat(a, b) ¦ maps.Copy(to, from)
%- Sort ¦  ¦ slices.Sort(s) ¦ slices.Sorted(maps.Keys(m))
%- Walk ¦ for i, r := range s ¦ for i, x := range s ¦ for k, v := range m
"""##

    static let html = ##"""
= HTML | · Living Standard · runs in the app
@ The page
|<!DOCTYPE html>
|<html lang="en">
|<head>
|  <meta charset="utf-8">
|  <meta name="viewport" content="width=device-width">
|  <title>My page</title>
|  <link rel="stylesheet" href="style.css">
|  <script src="app.js" defer></script>
|</head>
|<body>
|  <h1>Hello</h1>
|</body>
|</html>
`<!DOCTYPE html>`: always the first line. `lang`: the language of the text.
`<meta name="viewport" …>`: without it, phones show the page very small.
`<meta name="description" content="…">`: the text shown by search engines.
`<link rel="icon" href="icon.png">`: the icon of the tab.
`<style>…</style>`, `<script>…</script>`: CSS and JavaScript inside the page.
`defer`: the script runs when the page is ready. `type="module"`: a script with `import`, always deferred.
@ How it is written
`<tag attribute="value">content</tag>`: an element. The names are written in lowercase.
`<img>`, `<br>`, `<hr>`, `<input>`, `<meta>`, `<link>`: have no content and no closing tag.
`<!-- comment -->`: isn't shown.
`&lt;` `&gt;` `&amp;` `&quot;` `&nbsp;` `&copy;`: `<`, `>`, `&`, `"`, a space that doesn't break the line, ©. `&#8364;` is the character with that code (€).
More spaces and new lines count as one space.
# Attributes for every element
`id="menu"`: a name, only once in the page. `class="box big"`: one or more names, for CSS and JavaScript.
`style="color: red"`: CSS for this element only. `title="…"`: the text shown under the pointer.
`hidden`: not shown. `data-price="10"`: your own data, read in JavaScript with `el.dataset.price`.
`tabindex="0"`: can be reached with the Tab key. `contenteditable`: the user can write in it.
@ Text
`<h1>` … `<h6>`: titles, from the most important. One `<h1>` for each page, without skipping levels.
`<p>`: paragraph. `<br>`: new line. `<hr>`: change of topic, drawn as a line.
`<strong>`: important. `<em>`: stressed. `<b>`, `<i>`: only bold, only italic.
`<mark>`: highlighted. `<small>`: side notes. `<del>`, `<ins>`: removed, added.
`<sub>`, `<sup>`: below and above the line, as in H₂O and x².
`<code>`: code. `<pre>`: keeps spaces and new lines. `<kbd>`: a key to press.
`<blockquote cite="url">`, `<q>`: a long quotation, a short one.
`<abbr title="World Wide Web">WWW</abbr>`: an abbreviation. `<time datetime="2026-12-25">`: a date.
@ Links
`<a href="page.html">text</a>`: link to another page.
`href="https://…"`, `href="../index.html"`, `href="#menu"`: another site, the folder above, the element with that `id`.
`href="mailto:a@b.com"`, `href="tel:+39011"`: write an email, call.
`target="_blank"`: opens a new tab. `download`: saves the file instead of opening it.
@ Images, audio and video
`<img src="cat.jpg" alt="A cat asleep" width="600" height="400">`: `alt` says what the image shows; empty (`alt=""`) if it is only decoration.
`loading="lazy"`: loads the image only when it is near. `width` and `height` avoid jumps while the page loads.
|<figure>
|  <img src="chart.png" alt="Sales grow from May">
|  <figcaption>Sales in 2026</figcaption>
|</figure>
|
|<picture>
|  <source srcset="wide.jpg" media="(min-width: 800px)">
|  <img src="narrow.jpg" alt="The harbour">
|</picture>
|
|<video src="film.mp4" controls poster="first.jpg"></video>
|<audio src="song.mp3" controls></audio>
`controls`: shows the buttons. `autoplay muted loop`: starts alone (only without sound), again and again.
`<iframe src="…" title="Map"></iframe>`: another page inside this one.
`<svg>`, `<canvas>`: drawings made of shapes, drawings made with JavaScript.
@ Lists
|<ul>
|  <li>Bread</li>
|  <li>Milk
|    <ul><li>Fresh</li></ul>
|  </li>
|</ul>
|<ol start="3">
|  <li>Third</li>
|</ol>
|<dl>
|  <dt>HTML</dt>
|  <dd>The structure of a page</dd>
|</dl>
`<ul>`: with dots. `<ol>`: with numbers (`start`, `reversed`, `type="a"`). `<dl>`: terms and descriptions.
@ Tables
|<table>
|  <caption>Marks</caption>
|  <thead>
|    <tr><th scope="col">Name</th><th scope="col">Mark</th></tr>
|  </thead>
|  <tbody>
|    <tr><td>Ada</td><td>30</td></tr>
|    <tr><td colspan="2">No others</td></tr>
|  </tbody>
|</table>
`<tr>`: row. `<th>`: title cell, with `scope="col"` or `scope="row"`. `<td>`: cell.
`colspan="2"`, `rowspan="2"`: a cell as wide as two columns, as high as two rows.
Tables are for data, not for the layout of the page: for that there are grid and flex in CSS.
@ Structure of the page
`<header>`, `<footer>`: top and bottom of the page or of a section.
`<nav>`: the main links. `<main>`: the main content, only one.
`<section>`: a part with its title. `<article>`: something complete by itself, like a post.
`<aside>`: side content. `<address>`: contacts.
`<div>`, `<span>`: no meaning, a block and a piece of text, for CSS and JavaScript.
@ Forms
|<form action="/save" method="post">
|  <label for="mail">Email</label>
|  <input id="mail" name="mail" type="email" required>
|
|  <label>
|    <input type="checkbox" name="news" value="yes"> News
|  </label>
|
|  <select name="size">
|    <option value="s">Small</option>
|    <option value="l" selected>Large</option>
|  </select>
|
|  <textarea name="note" rows="4"></textarea>
|  <button type="submit">Send</button>
|</form>
`name`: the name of the value that is sent; without it the field isn't sent. `value`: the first value.
`<label for="id">`: the text of a field; a tap on it selects the field.
`method="get"`: the values go in the address. `method="post"`: in the body of the request.
`<button type="button">`: only for JavaScript; in a form the default is `submit`.
`<fieldset>` with `<legend>`: a group of fields with a title.
`<datalist id="cities">` with `<input list="cities">`: suggestions while typing.
`<progress value="3" max="10">`, `<meter value="0.6">`, `<output>`: progress, a measure, a result.
# Types of input
`text`, `email`, `password`, `url`, `tel`, `search`: text, with the right keyboard on phones.
`number`, `range`: number, slider, with `min`, `max` and `step`.
`date`, `time`, `datetime-local`, `month`: date and time.
`checkbox`, `radio`: yes or no; one of more, with the same `name`.
`file`: a file; `accept="image/*"` only images, `multiple` more than one. `color`: a color. `hidden`: not shown.
# Checks and help
`required`: can't be empty. `minlength`, `maxlength`, `pattern="[A-Z]{3}"`: length, form of the text.
`placeholder="…"`: an example in the empty field; it doesn't replace the label.
`disabled`: can't be used and isn't sent. `readonly`: can't be changed but is sent.
`autocomplete="email"`, `autofocus`: lets the browser fill it, ready to write.
@ Interactive elements
|<details>
|  <summary>More</summary>
|  <p>Shown after a tap.</p>
|</details>
|
|<button popovertarget="tip">Help</button>
|<div id="tip" popover>Closes with a tap outside.</div>
|
|<dialog id="ask">
|  <form method="dialog"><button>Close</button></form>
|</dialog>
`dialog.showModal()`, `dialog.close()`: open and close the window from JavaScript.
`<template>`: HTML that isn't shown, to be copied with JavaScript.
@ Accessibility
Use the right element: `<button>` for an action, `<a>` for a link. They already work with the keyboard and with screen readers.
Every image has its `alt`, every field its `<label>`.
`aria-label="Close"`: the name of a button that has only an icon.
`aria-hidden="true"`: ignored by screen readers. `aria-expanded="false"`: says if a menu is open.
`role="alert"`: read at once when it changes.
% Which element to use
%: For ¦ Element ¦ Not
%- The title of a part ¦ <h2> ¦ <p><b>
%- An action ¦ <button> ¦ <div onclick>
%- Going to a page ¦ <a href> ¦ <button>
%- A list ¦ <ul>  <ol> ¦ <br> between lines
%- Important text ¦ <strong> ¦ <b>
%- Data in rows and columns ¦ <table> ¦ <div> in a grid
%- Columns of the page ¦ <div> with CSS grid ¦ <table>
%- The text of a field ¦ <label> ¦ placeholder
%- A window over the page ¦ <dialog> ¦ <div>
"""##

    static let java = ##"""
= Java | 25 · runs in the app
@ Basics
|public class Main {
|    public static void main(String[] args) {
|        String name = "Ada";
|        System.out.println("Hello " + name);
|    }
|}
`void main() { IO.println("Hello"); }`: from Java 25, a whole program without the class.
`// comment`, `/* comment */`: until the end of the line, on more lines. `/** … */` before a method documents it.
`int x = 5;`, `var y = 2.5;`: `var` takes the type of the value, only inside methods. `final`: can't be changed.
`import java.util.*;`: takes the classes of a package. `java.lang` is always there.
`System.out.println(x)`, `print(x)`, `printf("%d %.2f%n", n, x)`: write with a new line, without, with a format.
`+ - * /`, `%`, `x += 1`, `x++`: `7 / 2` is `3`, `7 / 2.0` is `3.5`.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic. For objects `==` asks if they are the same one: use `a.equals(b)`.
@ Types
`int`, `long` (`10L`), `short`, `byte`: integers. `double`, `float` (`1.5f`): decimals. `boolean`, `char` (`'a'`).
`Integer`, `Double`, `Boolean`, `Character`: the same as objects, needed in the lists; the change is automatic.
`(int) 3.9`: `3`, cuts the decimals. `Integer.MAX_VALUE`: the limit; going over it starts again from the negatives.
`Integer.parseInt(s)`, `Double.parseDouble(s)`: string to number. Throw `NumberFormatException`.
`String.valueOf(x)`: any value to string. `null`: no object.
`1_000_000`, `0xFF`, `0b101`: ways to write numbers. `BigInteger`, `BigDecimal`: without limits, in `java.math`.
@ Read from the keyboard
|Scanner in = new Scanner(System.in);
|int n = in.nextInt();
|in.nextLine();                    // the rest of that line
|String line = in.nextLine();
`in.next()`, `in.nextDouble()`: a word, a decimal. `in.hasNext()`: is there something left?
@ Conditions and loops
|if (a > b) {
|    System.out.println("bigger");
|} else if (a == b) {
|    System.out.println("equal");
|} else {
|    System.out.println("smaller");
|}
--
|for (int i = 0; i < 3; i++) System.out.println(i);
|for (String s : List.of("a", "b")) System.out.println(s);
|
|int n = 3;
|while (n > 0) n--;
|do { n++; } while (n < 3);
`cond ? x : y`: a condition inside an expression. `break`: leaves the loop. `continue`: next round.
|String day = "sat";
|String kind = switch (day) {
|    case "sat", "sun" -> "weekend";
|    default -> "work";
|};
@ Methods
|static int area(int w, int h) {
|    return w * h;
|}
|static int sum(int... values) {       // how many you want
|    int total = 0;
|    for (int v : values) total += v;
|    return total;
|}
|static <T> T first(List<T> list) {    // for any type
|    return list.get(0);
|}
`static`: belongs to the class, without an object. Two methods can have the same name with different parameters.
The arguments are copied; for an object the reference is copied, so a method can change what is inside.
@ String
`s.length()`, `s.charAt(i)`, `s.isEmpty()`, `s.isBlank()`: length, a character, empty, only spaces.
`s.equals(t)`, `s.equalsIgnoreCase(t)`, `s.compareTo(t)`: equal, equal in any case, order. Never `==`.
`s.substring(i, j)`: from `i` to `j` (excluded). `s.contains(t)`, `s.startsWith(t)`, `s.endsWith(t)`.
`s.indexOf(t)`, `s.lastIndexOf(t)`: position, or `-1`.
`s.toUpperCase()`, `s.toLowerCase()`, `s.strip()`, `s.repeat(3)`: a new string; the first one doesn't change.
`s.replace(a, b)`, `s.replaceAll("\\d+", "#")`: replace text, replace a pattern.
`s.split(",")`: array. `String.join(", ", list)`: the opposite. `s.toCharArray()`: array of characters.
`String.format("%5d %.2f %s", n, x, s)` or `"%d".formatted(n)`: with a format.
`Character.isDigit(c)`, `isLetter(c)`, `toUpperCase(c)`: checks and changes of a character.
|String text = """
|    More lines,
|      with their spaces
|    """;
|StringBuilder b = new StringBuilder();
|for (int i = 0; i < 3; i++) b.append(i).append(' ');
|b.insert(0, "> ").reverse();
@ Arrays
`int[] a = {1, 2, 3};`, `int[] a = new int[5];`: with values, five zeros. The size never changes.
`a.length`, `a[i]`: size (without brackets), an item. Outside: `ArrayIndexOutOfBoundsException`.
`int[][] m = new int[3][4];`: rows and columns, `m[i][j]`.
`Arrays.toString(a)`, `Arrays.sort(a)`, `Arrays.fill(a, 0)`: to print it, sort, fill.
`Arrays.copyOf(a, n)`, `a.clone()`, `Arrays.equals(a, b)`: copy with another size, copy, compare.
`Arrays.stream(a).sum()`, `.max().getAsInt()`: sum, biggest.
@ Lists, maps and sets
# `ArrayList` ↘
`List<String> l = new ArrayList<>();`: empty list. `List.of("a", "b")`: can't be changed; `new ArrayList<>(List.of(…))`: can be.
`l.add(x)`, `l.add(i, x)`, `l.addAll(m)`: add at the end, at a position, all of another one.
`l.get(i)`, `l.set(i, x)`, `l.getFirst()`, `l.getLast()`: read, change, first, last.
`l.remove(i)`, `l.remove(Integer.valueOf(5))`: remove by position, by value. `l.removeIf(x -> x < 0)`: by a test.
`l.size()`, `l.isEmpty()`, `l.contains(x)`, `l.indexOf(x)`: size, empty, is it there, where.
`Collections.sort(l)`, `Collections.reverse(l)`, `Collections.shuffle(l)`, `Collections.max(l)`.
`l.sort(Comparator.comparing(Person::name).thenComparing(Person::age).reversed())`: by more fields.
# `HashMap` ↘
`Map<String, Integer> m = new HashMap<>();`: `TreeMap` keeps the keys sorted, `LinkedHashMap` in order of insertion.
`m.put(k, v)`, `m.get(k)`, `m.getOrDefault(k, 0)`: add or change, read (`null` if missing), read with a default.
`m.containsKey(k)`, `m.remove(k)`, `m.size()`, `m.keySet()`, `m.values()`: is it there, remove, how many, keys, values.
`m.merge(k, 1, Integer::sum)`: adds 1 to the value, or puts 1. `m.computeIfAbsent(k, x -> new ArrayList<>()).add(v)`.
|Map<String, Integer> ages = new TreeMap<>(Map.of("Ada", 36));
|for (var e : ages.entrySet())
|    System.out.println(e.getKey() + " " + e.getValue());
# Others
`Set<Integer> s = new HashSet<>();`: `add`, `remove`, `contains`; `retainAll(t)` keeps the common ones, `addAll(t)` joins. `TreeSet`: sorted.
`Deque<Integer> d = new ArrayDeque<>();`: a stack with `push`, `pop`, `peek`; a queue with `add`, `poll`, `peek`.
`PriorityQueue<Integer> q = new PriorityQueue<>();`: `poll` gives the smallest.
`Iterator<T>`: to remove while walking, with `it.remove()`.
@ Classes
|class Animal {
|    private final String name;
|    static int count = 0;
|
|    Animal(String name) {
|        this.name = name;
|        count++;
|    }
|    String getName() { return name; }
|    String speak() { return "..."; }
|
|    @Override public String toString() { return name; }
|}
|
|class Dog extends Animal {
|    private int age;
|
|    Dog(String name, int age) {
|        super(name);
|        this.age = age;
|    }
|    @Override String speak() { return "Woof"; }
|}
`public`, `protected`, nothing, `private`: everybody, package and children, package, only this class.
`abstract class`, `abstract void f();`: can't be created, a method to be written by the children. `final`: can't be extended or replaced.
`equals` and `hashCode`: write both, to use the objects in a `HashMap`.
|interface Shape {
|    double area();
|    default String describe() { return "area " + area(); }
|}
|record Circle(double radius) implements Shape {   // ready to use
|    public double area() { return Math.PI * radius * radius; }
|}
|enum Color {
|    RED("#f00"), BLUE("#00f");
|    final String code;
|    Color(String code) { this.code = code; }
|}
`record`: constructor, `radius()`, `equals`, `hashCode` and `toString` are written by Java. Its fields can't change.
`Color.values()`, `Color.valueOf("RED")`, `c.name()`, `c.ordinal()`: all, from the name, name, position.
|sealed interface Shape permits Circle, Square {}
|record Circle(double r) implements Shape {}
|record Square(double side) implements Shape {}
|
|static double area(Shape s) {
|    return switch (s) {
|        case Circle(double r) -> Math.PI * r * r;
|        case Square q when q.side() == 0 -> 0;
|        case Square q -> q.side() * q.side();
|    };
|}
`if (x instanceof String s) …`: checks the type and gives it a name.
@ Lambdas and streams
`x -> x * 2`, `(a, b) -> a + b`, `() -> { … }`: small functions. `String::length`, `System.out::println`: an existing method.
`Function<A, B>` (`apply`), `Predicate<A>` (`test`), `Consumer<A>` (`accept`), `Supplier<A>` (`get`), `Runnable` (`run`): their types.
|List<String> names = List.of("Ada", "Bo", "Cleo");
|List<String> result = names.stream()
|    .filter(n -> n.length() > 2)
|    .map(String::toUpperCase)
|    .sorted()
|    .toList();
|int letters = names.stream().mapToInt(String::length).sum();
|Map<Integer, List<String>> groups =
|    names.stream().collect(Collectors.groupingBy(String::length));
`.limit(n)`, `.skip(n)`, `.distinct()`, `.flatMap(f)`: first, after, without duplicates, one list from many.
`.count()`, `.anyMatch(f)`, `.allMatch(f)`, `.findFirst()`, `.reduce(0, Integer::sum)`, `.forEach(f)`: the end of the stream.
`Collectors.joining(", ")`, `toSet()`, `toMap(k, v)`, `counting()`: ways to collect.
`IntStream.range(0, 5)`, `IntStream.rangeClosed(1, 5)`: numbers.
`Optional<T>`: `isPresent()`, `get()`, `orElse(x)`, `ifPresent(f)`, `map(f)`: a value that can be missing.
@ Errors
|try {
|    Integer.parseInt("x");
|} catch (NumberFormatException e) {
|    System.out.println(e.getMessage());
|} finally {
|    System.out.println("always");
|}
`throw new IllegalArgumentException("message")`: raises an error. `throws IOException`: the method may raise it.
`class MyException extends Exception`: must be caught or declared. `extends RuntimeException`: not.
`NullPointerException`: a method called on `null`. `ClassCastException`: wrong type.
`ConcurrentModificationException`: a list changed while walking on it: use `removeIf`.
`cannot find symbol`: the name doesn't exist, or an `import` is missing.
`incompatible types: possible lossy conversion`: a `double` in an `int`: write `(int)`.
@ Files
|Path p = Path.of("a.txt");
|Files.writeString(p, "first\nsecond\n");
|String all = Files.readString(p);
|List<String> lines = Files.readAllLines(p);
|
|try (var in = Files.newBufferedReader(p)) {   // closes by itself
|    String line;
|    while ((line = in.readLine()) != null) System.out.println(line);
|}
With `import java.nio.file.*;`. `Files.exists(p)`, `Files.delete(p)`, `Files.createDirectories(p)`, `Files.list(p)`.
`Files.write(p, lines, StandardOpenOption.APPEND)`: adds at the end.
@ Numbers, dates, threads
`Math.abs`, `Math.max`, `Math.min`, `Math.pow`, `Math.sqrt`, `Math.round`, `Math.floor`, `Math.ceil`, `Math.PI`.
`new Random().nextInt(6) + 1`: a number from 1 to 6. `Math.random()`: a decimal in [0, 1).
`LocalDate.now()`, `LocalDate.of(2026, 12, 25)`, `d.plusDays(7)`, `d.getDayOfWeek()`: with `java.time`.
`ChronoUnit.DAYS.between(a, b)`, `d.format(DateTimeFormatter.ofPattern("dd/MM/yyyy"))`: days between, to text.
`System.currentTimeMillis()`, `System.nanoTime()`: clocks. `Thread.sleep(100)`: waits.
|Thread t = new Thread(() -> System.out.println("other thread"));
|t.start();
|t.join();                        // waits for it to end
% The main operations on containers
%: Operation ¦ Array ¦ ArrayList ¦ HashMap ¦ HashSet
%- Create ¦ int[] a = {1, 2}; ¦ new ArrayList<>() ¦ new HashMap<>() ¦ new HashSet<>()
%- Fixed values ¦ {1, 2} ¦ List.of(1, 2) ¦ Map.of("a", 1) ¦ Set.of(1, 2)
%- How many ¦ a.length ¦ l.size() ¦ m.size() ¦ s.size()
%- Read ¦ a[i] ¦ l.get(i) ¦ m.get(k) ¦ 
%- Change ¦ a[i] = x ¦ l.set(i, x) ¦ m.put(k, x) ¦ 
%- Add ¦  ¦ l.add(x) ¦ m.put(k, x) ¦ s.add(x)
%- Remove ¦  ¦ l.remove(i) ¦ m.remove(k) ¦ s.remove(x)
%- Contains? ¦  ¦ l.contains(x) ¦ m.containsKey(k)¶m.containsValue(x) ¦ s.contains(x)
%- Sort ¦ Arrays.sort(a) ¦ Collections.sort(l) ¦ new TreeMap<>(m) ¦ new TreeSet<>(s)
%- To print ¦ Arrays.toString(a) ¦ l.toString() ¦ m.toString() ¦ s.toString()
"""##

    static let javascript = ##"""
= JavaScript | · ES2025 · runs in the app
@ Basics
`let x = 5`: a variable. `const x = 5`: can't be assigned again (what it contains can still change). `var`: old, avoid it.
`// comment`, `/* comment */`: until the end of the line, on more lines.
`console.log(a, b)`: writes in the terminal. `console.error(x)`: writes an error.
`typeof x`: `"number"`, `"string"`, `"boolean"`, `"undefined"`, `"object"` (also for `null` and arrays), `"function"`, `"bigint"`, `"symbol"`.
`undefined`: not assigned. `null`: empty on purpose.
`===`, `!==`: equal and different. Avoid `==`, which converts the types first (`"1" == 1` is `true`).
`&&`, `||`, `!`: and, or, not. `a ?? b`: `b` only if `a` is `null` or `undefined`.
`a?.b`, `a?.[i]`, `a?.()`: `undefined` instead of an error if `a` is `null` or `undefined`.
`a ||= b`, `a ??= b`, `a += b`, `a++`: change a variable from its value.
False in a condition: `false`, `0`, `NaN`, `""`, `null`, `undefined`. An empty array is true.
@ Conditions and loops
|if (a > b) {
|  console.log("bigger");
|} else if (a === b) {
|  console.log("equal");
|} else {
|  console.log("smaller");
|}
`cond ? x : y`: a condition inside an expression.
|for (let i = 0; i < 3; i++) console.log(i);
|
|for (const x of ["a", "b"]) console.log(x);      // values
|for (const key in { a: 1, b: 2 }) console.log(key);  // keys
|for (const [i, x] of ["a", "b"].entries()) console.log(i, x);
|
|let n = 3;
|while (n > 0) n--;
|do { n++; } while (n < 3);
`break`: leaves the loop. `continue`: next round.
|switch (color) {
|  case "red":
|  case "orange":
|    console.log("warm");
|    break;               // without it, the next case runs too
|  default:
|    console.log("other");
|}
@ Functions
|function area(width, height = 1) {
|  return width * height;
|}
|const double = (x) => x * 2;
|const point = (x, y) => ({ x, y });   // brackets around an object
`function f(...args)`: `args` is an array with all the arguments left.
`f(...array)`: passes the items as separate arguments.
Without `return` the result is `undefined`. An arrow function uses the `this` of the code around it.
|function counter() {
|  let n = 0;
|  return () => ++n;      // remembers n (closure)
|}
|const next = counter();
|next(); next();          // 2
--
|function* countdown(n) {
|  while (n > 0) yield n--;
|}
|[...countdown(3)];       // [3, 2, 1]
@ Numbers and Math
There is one type, `number`, with about 16 digits: `0.1 + 0.2 !== 0.3`. `10n` is a `bigint`, an integer without limits.
`+ - * /`, `%` (remainder), `**` (power).
`Number(s)`: string to number, `NaN` if it can't. `parseInt(s, 10)`, `parseFloat(s)`: read the number at the start of the string.
`Number.isNaN(x)`, `Number.isInteger(x)`: checks.
`x.toFixed(2)`: string with 2 decimals. `n.toString(2)`: in base 2.
`x.toLocaleString("en")`: string with the separators of a language.
`Math.round(x)`, `Math.floor(x)`, `Math.ceil(x)`, `Math.trunc(x)`: nearest, below, above, without decimals.
`Math.abs(x)`, `Math.sqrt(x)`, `Math.hypot(a, b)`, `Math.sign(x)`: absolute value, square root, hypotenuse, sign.
`Math.min(a, b)`, `Math.max(...array)`: smallest, biggest.
`Math.random()`: a number in [0, 1). From 1 to 6: `Math.floor(Math.random() * 6) + 1`.
`Math.PI`, `Math.E`, `Infinity`: constants.
@ Strings
`"abc"`, `'abc'`: the same. A string never changes: every method returns a new one.
`ˋHello ${name}, ${1 + 1}ˋ`: template string, with values inside and on more lines.
`s.length`: number of characters. It isn't a method.
`s[i]`, `s.at(-1)`: a character, the last one.
`s.slice(i, j)`: from `i` (included) to `j` (excluded); negative numbers count from the end.
`s.toUpperCase()`, `s.toLowerCase()`: uppercase, lowercase.
`s.trim()`, `s.trimStart()`, `s.trimEnd()`: without spaces and new lines at the ends.
`s.includes(t)`, `s.startsWith(t)`, `s.endsWith(t)`: `true` or `false`.
`s.indexOf(t)`, `s.lastIndexOf(t)`: first and last position, or `-1`.
`s.replace(t, u)`: replaces the first one. `s.replaceAll(t, u)`: replaces them all.
`s.split(",")`: array of the pieces. `array.join(", ")`: the opposite.
`s.padStart(5, "0")`, `s.padEnd(5)`: fills up to 5 characters.
`s.repeat(n)`: repeats `n` times.
`s.charCodeAt(i)`, `String.fromCharCode(n)`: code of a character and back.
`s.localeCompare(t)`: negative, `0` or positive; to sort text with accents.
`String(x)`: any value to string.
# Regular expressions
`/\d+/g`: a pattern; `g` finds them all, `i` ignores uppercase and lowercase.
`re.test(s)`: `true` if it matches.
`s.match(/(\w+)@(\w+)/)`: the match and its groups, or `null`.
`s.matchAll(/\d+/g)`: every match, with its groups.
`s.replace(/\s+/g, " ")`: replaces what matches; `$1` in the new text is the first group.
@ Arrays
`[1, 2, 3]`, `[]`, `Array.from({ length: 3 }, (_, i) => i)`: ways to create them; the last one gives `[0, 1, 2]`.
`a.length`, `a[i]`, `a.at(-1)`: size, an item (`undefined` if it isn't there), the last one.
`a.push(x)`, `a.pop()`: adds at the end, removes the last one and returns it.
`a.unshift(x)`, `a.shift()`: the same at the start.
`a.splice(i, n, x, y)`: from `i` removes `n` items and puts `x` and `y`. Changes the array.
`a.slice(i, j)`: a copy from `i` to `j` (excluded).
`[...a, ...b]`, `a.concat(b)`: a new array with both.
`a.includes(x)`, `a.indexOf(x)`: is it there, where (or `-1`).
`a.reverse()`, `a.toReversed()`: reverses in place, reversed copy.
`a.sort()`: sorts in place @as text@ (`10` comes before `9`). Numbers: `a.sort((x, y) => x - y)`. `a.toSorted(f)`: sorted copy.
`Array.isArray(x)`: `true` for an array.
# With a function for every item
`a.map(x => x * 2)`: a new array with the results.
`a.filter(x => x > 0)`: only the items that pass the test.
`a.reduce((sum, x) => sum + x, 0)`: one value from all the items.
`a.find(f)`, `a.findIndex(f)`, `a.findLast(f)`: first item, its position, last item that pass the test.
`a.some(f)`, `a.every(f)`: `true` if at least one, if all pass the test.
`a.forEach((x, i) => …)`: runs the function for every item.
`a.flat()`, `a.flatMap(f)`: takes the items out of the arrays inside.
`Object.groupBy(a, f)`: an object with the items divided by the result of `f`.
# Take values apart
|const [first, second, ...others] = [1, 2, 3, 4];
|const { name, age = 18, city: town } = { name: "Ada", city: "Rome" };
|let a = 1, b = 2;
|[a, b] = [b, a];         // swap
@ Objects
|const user = {
|  name: "Ada",
|  age: 36,
|  greet() { return "Hi " + this.name; },
|};
|user.name;               // same as user["name"]
|user.city = "Rome";      // adds or changes
|delete user.age;
`{ name, age }`: short for `{ name: name, age: age }`. `{ [key]: x }`: the name of the key is in a variable.
`{ ...a, ...b }`: a new object with the keys of both; the last one wins.
`"name" in o`, `Object.hasOwn(o, "name")`: `true` if the key exists.
`Object.keys(o)`, `Object.values(o)`, `Object.entries(o)`: arrays of the keys, the values, the pairs.
`Object.fromEntries(pairs)`: the object from the pairs.
`Object.freeze(o)`: it can't be changed any more.
`structuredClone(o)`: a full copy, also of what is inside.
Objects and arrays are compared by identity: `{} === {}` is `false`.
@ Map and Set
`new Map([["a", 1]])`: keys of any type, in order of insertion.
`m.set(k, v)`, `m.get(k)`, `m.has(k)`, `m.delete(k)`, `m.size`: add, read, check, remove, how many.
`for (const [k, v] of m)`: all the pairs.
`new Set([1, 2, 2])`: values without duplicates. `[...new Set(a)]`: an array without duplicates.
`s.add(x)`, `s.has(x)`, `s.delete(x)`, `s.size`: add, check, remove, how many.
`s.union(t)`, `s.intersection(t)`, `s.difference(t)`: new sets from two.
@ Classes
|class Animal {
|  static count = 0;
|  #secret = 42;          // private
|
|  constructor(name) {
|    this.name = name;
|    Animal.count++;
|  }
|  get upper() { return this.name.toUpperCase(); }
|  set nick(value) { this.name = value; }
|  speak() { return "..."; }
|}
|
|class Dog extends Animal {
|  constructor(name, age) {
|    super(name);
|    this.age = age;
|  }
|  speak() { return super.speak() + "Woof"; }
|}
`x instanceof Dog`: `true` if it was made by that class or by one that extends it.
`toString()`: used when the object becomes a string.
`[Symbol.iterator]()`: what `for…of` and `...` use.
@ Errors
|try {
|  JSON.parse("{");
|} catch (e) {
|  console.log(e.name, e.message);
|} finally {
|  console.log("always");
|}
`throw new Error("message")`: raises an error. `new Error("message", { cause: e })` keeps the first one.
`class MyError extends Error {}`: your own error.
`TypeError`: a method of `undefined` or `null`, or a call of something that isn't a function.
`ReferenceError`: the name doesn't exist. `SyntaxError`: the code, or the JSON, isn't written correctly.
`RangeError`: a number outside the limits, or a function that calls itself too many times.
@ Promises, async and await
|const wait = (ms) => new Promise((done) => setTimeout(done, ms));
|
|async function load() {
|  await wait(10);
|  return "ready";
|}
|
|load()
|  .then((text) => console.log(text))
|  .catch((error) => console.error(error))
|  .finally(() => console.log("end"));
`await p`: waits for a promise and gives its value; errors go to `try` / `catch`. Only in an `async` function or in a module.
`Promise.all([p, q])`: waits for all, stops at the first error. `Promise.allSettled([p, q])`: waits for all, errors included.
`Promise.race([p, q])`: the first that ends. `Promise.any([p, q])`: the first that succeeds.
`setTimeout(f, ms)`, `setInterval(f, ms)`: run `f` once, or again and again. `clearTimeout(id)`, `clearInterval(id)` stop them.
|async function getUser(id) {
|  const response = await fetch(ˋhttps://example.com/users/${id}ˋ);
|  if (!response.ok) throw new Error(response.status);
|  return response.json();
|}
@ JSON and dates
`JSON.stringify(x, null, 2)`: value to JSON text, with spaces to read it better.
`JSON.parse(s)`: JSON text to value. Raises `SyntaxError`.
`new Date()`: now. `new Date(2026, 11, 25)`: 25 December, because months start at `0`.
`d.getFullYear()`, `d.getMonth()`, `d.getDate()`, `d.getDay()`: year, month (from 0), day, day of the week (Sunday is `0`).
`d.getTime()`, `Date.now()`: milliseconds since 1 January 1970.
`d.toISOString()`: `"2026-12-25T10:00:00.000Z"`. `d.toLocaleDateString("en")`: in the way of a language.
@ Modules
`export function f() {}`, `export const x = 1`: what other files can use. `export default f`: the main one.
`import f, { x, y as z } from "./file.js"`: takes them. `import * as m from "./file.js"`: all together.
`const m = require("./file.js")`, `module.exports = { f, x }`: the older way of Node (CommonJS).
@ The web page (DOM)
`document.querySelector(".box")`: first element for a CSS selector, or `null`. `document.querySelectorAll("li")`: all of them.
`el.textContent = s`: changes the text. `el.innerHTML = s`: reads `s` as HTML; never with text written by the user.
`el.classList.add("on")`, `.remove("on")`, `.toggle("on")`: change the classes.
`el.style.color = "red"`: changes the style. `el.setAttribute("href", s)`: changes an attribute.
`document.createElement("li")`, `el.append(child)`, `el.remove()`: create, add, remove.
|const button = document.querySelector("#save");
|button.addEventListener("click", (event) => {
|  event.preventDefault();
|  button.textContent = "Saved";
|});
Events used most: `click`, `input`, `change`, `submit`, `keydown`, `pointermove`, `load`.
`localStorage.setItem("k", s)`, `localStorage.getItem("k")`: keep a string in the browser.
% The main operations on containers
%: Operation ¦ Array ¦ Object ¦ Map ¦ Set
%- Create ¦ [1, 2] ¦ { a: 1 } ¦ new Map([["a", 1]]) ¦ new Set([1, 2])
%- How many ¦ a.length ¦ Object.keys(o).length ¦ m.size ¦ s.size
%- Read ¦ a[i]¶a.at(-1) ¦ o.k¶o[k] ¦ m.get(k) ¦ 
%- Change ¦ a[i] = x ¦ o.k = x ¦ m.set(k, x) ¦ 
%- Add ¦ a.push(x)¶a.unshift(x) ¦ o.k = x ¦ m.set(k, x) ¦ s.add(x)
%- Remove ¦ a.pop()¶a.splice(i, 1) ¦ delete o.k ¦ m.delete(k) ¦ s.delete(x)
%- Contains? ¦ a.includes(x) ¦ k in o ¦ m.has(k) ¦ s.has(x)
%- Copy ¦ [...a] ¦ { ...o } ¦ new Map(m) ¦ new Set(s)
%- Join two ¦ [...a, ...b] ¦ { ...o, ...p } ¦ new Map([...m, ...n]) ¦ s.union(t)
%- Walk ¦ for (const x of a) ¦ for (const k in o) ¦ for (const [k, v] of m) ¦ for (const x of s)
%- To array ¦  ¦ Object.entries(o) ¦ [...m] ¦ [...s]
"""##

    static let kotlin = ##"""
= Kotlin | 2.2 · runs over SSH
@ Basics
|fun main() {
|    val name = "Ada"
|    println("Hello $name")
|}
`// comment`, `/* comment */`: until the end of the line, on more lines. No `;` is needed.
`val x = 5`: can't be assigned again. `var x = 5`: can be. `val x: Long = 5`: with the type. `const val MAX = 10`: outside functions.
`println(x)`, `print(x)`: write with and without a new line. `readln()`, `readlnOrNull()`: read a line.
`"$name is ${age + 1}"`: values inside a string.
`+ - * /`, `%`, `x += 1`, `x++`: `7 / 2` is `3`, `7 / 2.0` is `3.5`.
`==`: same value (it calls `equals`). `===`: the same object. `&&`, `||`, `!`: logic. `a to b`: a pair.
@ Types
`Int`, `Long` (`5L`), `Double`, `Float` (`1.5f`), `Boolean`, `Char` (`'a'`), `String`, `Any`, `Unit` (nothing).
`x.toInt()`, `x.toDouble()`, `x.toString()`: always written, there are no automatic changes. `3.9.toInt()` is `3`.
`"12".toInt()`, `"x".toIntOrNull()`: string to number: `NumberFormatException`, or `null`.
`x is String`, `x !is Int`, `x as String`, `x as? String`: checks; after `is`, `x` already has that type. `as?` gives `null`.
`Int.MAX_VALUE`, `1_000_000`, `0xff`, `0b101`, `x and y`, `x shl 2`: limit, ways to write numbers, operations on bits.
# Null
`String?`: can be `null`; without `?` it can't.
`s?.length`: `null` if `s` is `null`. `s ?: "none"`: a default. `s!!`: stops if it is `null`. `s?.let { println(it) }`: only if there is one.
@ Conditions and loops
|val a = 2
|if (a > 1) {
|    println("bigger")
|} else {
|    println("smaller")
|}
|val kind = if (a > 1) "many" else "one"       // gives a value
|
|for (i in 0..<3) println(i)                   // 0 1 2
|for (i in 1..3) println(i)                    // 1 2 3
|for (i in 10 downTo 1 step 3) println(i)
|for (x in listOf("a", "b")) println(x)
|for ((i, x) in listOf("a", "b").withIndex()) println("$i $x")
|repeat(3) { println(it) }
|
|var n = 3
|while (n > 0) n--
|do { n++ } while (n < 3)
--
|val x: Any = 7
|val text = when (x) {
|    0 -> "zero"
|    in 1..9 -> "small"
|    is String -> "text of ${x.length}"
|    else -> "other"
|}
|val sign = when {                             // instead of many if
|    n < 0 -> "negative"
|    else -> "positive"
|}
`break`, `continue`, `break@outer` with `outer@ for (…)`: leaves, next round, leaves the outside loop.
@ Functions
|fun area(w: Double, h: Double = 1.0): Double {
|    return w * h
|}
|fun double(x: Int) = x * 2                    // on one line
|fun sum(vararg values: Int) = values.sum()
|fun <T> first(list: List<T>): T = list[0]
|fun String.shout() = uppercase() + "!"        // new method
|infix fun Int.plusTwice(x: Int) = this + x * 2
`area(h = 2.0, w = 3.0)`: with the names. `sum(*array)`: the items of an array.
|val twice: (Int) -> Int = { x -> x * 2 }
|val add = { a: Int, b: Int -> a + b }
|fun apply(x: Int, f: (Int) -> Int) = f(x)
|apply(5) { it * 3 }                           // it = the only one
|apply(5, twice)
|listOf("a").map(String::uppercase)            // existing method
`x.let { … }`, `x.also { … }`: with `it`; result of the block, or `x`. `x.apply { … }`, `x.run { … }`: with `this`; `x`, or the result. `with(x) { … }`.
@ Strings
`s.length`, `s[0]`, `s.first()`, `s.last()`, `s.isEmpty()`, `s.isBlank()`: length, characters, empty, only spaces.
`s.substring(1, 3)`, `s.take(3)`, `s.drop(1)`, `s.takeLast(2)`: pieces; the end is excluded.
`s.uppercase()`, `s.lowercase()`, `s.trim()`, `s.reversed()`, `s.repeat(3)`, `s.replaceFirstChar { it.uppercase() }`.
`"a" in s`, `s.startsWith(t)`, `s.endsWith(t)`, `s.indexOf(t)`, `s.count { it == 'a' }`: `-1` if it isn't there.
`s.replace("a", "b")`, `s.split(",")`, `s.lines()`, `list.joinToString(", ")`: replace, pieces, lines, joined.
`s.padStart(5, '0')`, `"%.2f %05d".format(x, n)`: fill, with a format. `c.isDigit()`, `c.digitToInt()`, `c.code`: for a character.
`s.removePrefix("a")`, `s.substringBefore("=")`, `s.substringAfter("=")`: parts of a text.
|val text = """
|    More lines,
|      with their spaces
|""".trimIndent()
|val b = StringBuilder()
|for (i in 1..3) b.append(i).append(' ')
|val made = buildString { append("a"); append(1) }
`Regex("\\d+").findAll(s)`, `s.matches(Regex("[a-z]+"))`, `s.replace(Regex("\\s+"), " ")`: patterns.
@ Lists, maps and sets
`listOf(1, 2)`: can't be changed. `mutableListOf(1, 2)`: can be. The same with `mapOf`, `setOf`. `emptyList<Int>()`.
`arrayOf(1, 2)`, `intArrayOf(1, 2)`, `IntArray(5)`, `Array(3) { it * 2 }`: arrays, five zeros, from a function.
`l[0]`, `l.getOrNull(9)`, `l.first()`, `l.last()`, `l.size`, `l.indices`: read, without errors, first, last, how many, positions.
`l.add(x)`, `l.add(i, x)`, `l[i] = x`, `l.remove(x)`, `l.removeAt(i)`, `l.removeAll { it < 0 }`, `l += x`: only for the ones that can change.
`x in l`, `l.indexOf(x)`, `l + x`, `l - x`, `l.subList(1, 3)`: is it there, where, new lists.
`val (a, b) = l`: takes the values apart. `List(3) { MutableList(4) { 0 } }`: rows and columns.
|val ages = mutableMapOf("Ada" to 36)
|ages["Bo"] = 20                               // adds or changes
|ages["Bo"]                                    // Int?
|ages.getOrDefault("Cy", 0)
|for ((name, age) in ages) println("$name $age")
|
|val counts = mutableMapOf<Char, Int>()
|for (c in "banana") counts[c] = (counts[c] ?: 0) + 1
`m.containsKey(k)` or `k in m`, `m.remove(k)`, `m.keys`, `m.values`, `m.getOrPut(k) { mutableListOf() }.add(v)`.
`s union t`, `s intersect t`, `s subtract t`: sets. `ArrayDeque<Int>()`: `addLast`, `removeFirst`, for stacks and queues.
# With a function for every item
|data class Person(val name: String, val age: Int)
|val people = listOf(Person("Ada", 36), Person("Bo", 20))
|
|people.filter { it.age > 30 }.map { it.name }   // [Ada]
|people.sortedBy { it.age }
|people.sortedWith(compareBy({ -it.age }, { it.name }))
|people.groupBy { it.age > 30 }
|people.maxBy { it.age }.name
|people.associate { it.name to it.age }          // a map
`any`, `all`, `none`, `count`, `find`, `partition`: checks, how many, first or `null`, two lists.
`sum`, `sumOf { it.age }`, `average`, `min`, `max`, `minOrNull`, `fold(0) { a, x -> a + x }`, `reduce`: one value.
`sorted`, `sortedDescending`, `reversed`, `distinct`, `take`, `drop`, `zip`, `flatten`, `flatMap`, `chunked(2)`, `windowed(2)`, `shuffled`, `random`.
`l.asSequence()`: one item at a time, for long lists. `generateSequence(1) { it * 2 }.take(5).toList()`.
@ Classes
|open class Animal(val name: String, var age: Int = 0) {
|    init { require(name.isNotEmpty()) }
|
|    val isOld: Boolean get() = age > 10       // calculated
|    var nick = name
|        set(value) { field = value.trim() }
|
|    open fun speak() = "..."
|    override fun toString() = name
|
|    companion object {                        // of the class
|        var count = 0
|        fun create() = Animal("New")
|    }
|}
|class Dog(name: String, private val breed: String) : Animal(name) {
|    override fun speak() = super.speak() + "Woof"
|}
`Dog("Rex", "pug")`: no `new`. Classes and methods can be extended only if they are `open`. `private`, `protected`, `internal`, `public` (the default).
`abstract class`, `interface`: to be completed by others. `lateinit var x: T`, `val x by lazy { … }`: given later, calculated the first time.
|data class Point(val x: Int, val y: Int) {     // ==, toString…
|    operator fun plus(o: Point) = Point(x + o.x, y + o.y)
|}
|val p = Point(1, 2).copy(y = 5)
|
|enum class Color(val code: String) { RED("#f00"), BLUE("#00f") }
|object Settings { var dark = true }            // only one
|
|sealed interface Shape
|data class Circle(val r: Double) : Shape
|data class Box(val w: Double, val h: Double) : Shape
|fun size(s: Shape) = when (s) {                // no else needed
|    is Circle -> 3.14 * s.r * s.r
|    is Box -> s.w * s.h
|}
`val (x, y) = p`: takes the fields apart, inside a function. `Color.entries`, `Color.valueOf("RED")`, `c.name`, `c.ordinal`: all, from the name, name, position.
@ Errors
|try {
|    "x".toInt()
|} catch (e: NumberFormatException) {
|    println(e.message)
|} finally {
|    println("always")
|}
|val n = try { "x".toInt() } catch (e: Exception) { 0 }
`throw IllegalArgumentException("message")`: raises an error. `require(x > 0) { "message" }`, `check(ok)`, `error("message")`: in short.
`runCatching { f() }.getOrElse { 0 }`: the result or a default. `class MyError(m: String) : Exception(m)`: your own error.
`NullPointerException`: from `!!`. `IndexOutOfBoundsException`, `NoSuchElementException`: outside the list, `first()` of an empty one.
`Unresolved reference`: the name doesn't exist. `Type mismatch`: a conversion is missing. `Only safe (?.) … calls are allowed`: it may be `null`.
`Val cannot be reassigned`: use `var`.
@ Files, numbers, time
|import java.io.File
|
|val f = File("a.txt")
|f.writeText("first\nsecond\n")
|f.appendText("third\n")
|f.readText()
|f.readLines()                                 // List<String>
|f.forEachLine { println(it) }
|f.bufferedReader().use { println(it.readLine()) }  // closes
`f.exists()`, `f.delete()`, `File(dir, "a.txt")`, `f.name`, `f.extension`, `f.listFiles()`: files and folders.
`kotlin.math.sqrt(x)`, `abs(x)`, `x.pow(2)`, `round(x)`, `x.roundToInt()`, `maxOf(a, b)`, `x.coerceIn(1, 6)`, `PI`: with `import kotlin.math.*`.
`(1..6).random()`, `Random.nextDouble()`: random. `System.currentTimeMillis()`, `measureTimeMillis { … }`: time.
`java.time.LocalDate.of(2026, 12, 25).plusDays(7)`: dates, as in Java: all its classes can be used.
@ Coroutines
|import kotlinx.coroutines.*
|
|suspend fun load(): Int {
|    delay(100)                                // waits, no block
|    return 42
|}
|fun main() = runBlocking {
|    val a = async { load() }
|    val b = async { load() }                  // together
|    println(a.await() + b.await())
|    launch { println("no result") }
|}
They need the library `kotlinx-coroutines-core`. `withContext(Dispatchers.IO) { … }`: on another thread. `flow { emit(1) }`: values one at a time.
`sequence { yield(1) }`: values one at a time, without libraries.
`kotlinc main.kt -include-runtime -d main.jar && java -jar main.jar`: compiles and runs.
% The main operations on containers
%: Operation ¦ List ¦ MutableList ¦ Map ¦ Set
%- Create ¦ listOf(1, 2) ¦ mutableListOf(1, 2) ¦ mapOf("a" to 1)¶mutableMapOf("a" to 1) ¦ setOf(1, 2)¶mutableSetOf(1, 2)
%- How many ¦ l.size ¦ l.size ¦ m.size ¦ s.size
%- Read ¦ l[i]¶l.getOrNull(i) ¦ l[i] ¦ m[k]¶m.getValue(k) ¦ 
%- Change ¦  ¦ l[i] = x ¦ m[k] = x ¦ 
%- Add ¦ l + x ¦ l.add(x)¶l.add(i, x) ¦ m[k] = x ¦ s.add(x)
%- Remove ¦ l - x ¦ l.remove(x)¶l.removeAt(i) ¦ m.remove(k) ¦ s.remove(x)
%- Contains? ¦ x in l ¦ x in l ¦ k in m¶m.containsValue(x) ¦ x in s
%- Join two ¦ a + b ¦ l.addAll(b) ¦ m + n ¦ a union b
%- Sort ¦ l.sorted() ¦ l.sort() ¦ m.toSortedMap() ¦ s.sorted()
%- Walk ¦ for (x in l) ¦ for (x in l) ¦ for ((k, v) in m) ¦ for (x in s)
"""##

    static let lua = ##"""
= Lua | 5.4 · runs in the app
@ Basics
|local name = "Ada"
|print("Hello " .. name)
`-- comment`, `--[[ comment ]]`: until the end of the line, on more lines. No `;` is needed.
`local x = 5`: a variable of this block. Without `local` it is global: better to always write it.
`local a, b = 1, 2`, `a, b = b, a`: two at once, swap. `local x <const> = 5`: can't be changed.
`print(a, b)`, `io.write(a, b)`: write with tabs and a new line, without.
`io.read()`, `io.read("n")`, `io.read("a")`: a line, a number, everything. `nil` at the end.
`type(x)`: `"nil"`, `"boolean"`, `"number"`, `"string"`, `"table"`, `"function"`, `"thread"`, `"userdata"`.
`+ - * /`, `//` (integer division), `%`, `^` (power): `7 / 2` is `3.5`, `7 // 2` is `3`. There is no `+=`.
`==`, `~=` (different), `<`, `<=`, `>`, `>=`: comparisons. `&`, `|`, `~`, `<<`, `>>`: on bits.
`and`, `or`, `not`: logic. Only `false` and `nil` are false: `0` and `""` are true.
`x = x or 5`: a default value. `cond and a or b`: a condition inside an expression (`a` can't be false).
`tostring(x)`, `tonumber(s)`, `tonumber("ff", 16)`: conversions; `nil` if it isn't a number.
@ Conditions and loops
|if a > b then
|  print("bigger")
|elseif a == b then
|  print("equal")
|else
|  print("smaller")
|end
--
|for i = 1, 3 do print(i) end          -- 1 2 3
|for i = 10, 1, -3 do print(i) end     -- 10 7 4 1
|for i, x in ipairs({ "a", "b" }) do print(i, x) end
|for k, v in pairs({ x = 1, y = 2 }) do print(k, v) end
|
|local n = 3
|while n > 0 do n = n - 1 end
|repeat n = n + 1 until n == 3
`break`: leaves the loop. There is no `continue`: use `goto continue` with `::continue::` at the end of the loop.
`ipairs`: the list, in order, until the first `nil`. `pairs`: all the keys, in any order.
@ Functions
|local function area(w, h)
|  h = h or 1                          -- default
|  return w * h
|end
|local function minmax(a, b)
|  if a < b then return a, b end
|  return b, a
|end
|local low, high = minmax(5, 2)
|
|local double = function(x) return x * 2 end
--
|local function sum(...)
|  local total = 0
|  for _, v in ipairs({ ... }) do total = total + v end
|  return total, select("#", ...)      -- and how many
|end
|sum(table.unpack({ 1, 2, 3 }))
--
|local function counter()
|  local n = 0
|  return function()                   -- remembers n
|    n = n + 1
|    return n
|  end
|end
`f{ x = 1 }`, `f"text"`: brackets can be left out with one table or one string.
@ Strings
`"a\n"`, `'a\n'`: the same. `[[text]]`: on more lines, as it is. A string never changes.
`a .. b`, `#s`: joins, length in bytes. `("ab"):rep(3, "-")`: `ab-ab-ab`.
`s:sub(i, j)`: from `i` to `j`, both included, from 1; `s:sub(-3)`: the last 3.
`s:upper()`, `s:lower()`, `s:reverse()`, `s:len()`: uppercase, lowercase, reversed, length.
`s:byte(i)`, `string.char(97)`: code of a character and back. `utf8.len(s)`, `utf8.char(8364)`: with accents and symbols.
`string.format("%5.2f %s %d %q", x, s, n, t)`: with a format, like in C.
`s:find(t, 1, true)`: start and end of `t`, or `nil`; `true` means plain text, not a pattern.
# Patterns
`%d` digit, `%a` letter, `%w` letter or digit, `%s` space, `%p` punctuation, `.` any; with a capital letter the opposite.
`+` one or more, `*` zero or more, `-` as few as possible, `?` zero or one, `^` start, `$` end, `[abc]`, `[^abc]`, `%.` a dot.
`s:match("(%d+)-(%d+)")`: the groups, or `nil`. `s:gsub("%s+", " ")`: the new string and how many changes.
|for word in ("one two"):gmatch("%a+") do print(word) end
|local text = ("  hi  "):match("^%s*(.-)%s*$")   -- trim
|
|local function split(s, sep)
|  local out = {}
|  for part in (s .. sep):gmatch("(.-)" .. sep) do
|    out[#out + 1] = part
|  end
|  return out
|end
@ Tables: lists
The table is the only structure of Lua: list, dictionary and object. Lists start from 1.
`{ 1, 2, 3 }`, `{}`: with values, empty. `#t`: how many items (without holes in the middle).
`t[1]`, `t[#t]`: first, last; `nil` if it isn't there.
`t[#t + 1] = x`, `table.insert(t, x)`, `table.insert(t, i, x)`: add at the end, at a position.
`table.remove(t)`, `table.remove(t, i)`: removes the last one or item `i`, and returns it.
`table.concat(t, ", ")`: one string. `table.unpack(t)`: all the values. `table.pack(...)`: a table, with `n`.
`table.sort(t)`, `table.sort(t, function(a, b) return a.age > b.age end)`: in place, by a rule.
`table.move(a, 1, #a, #b + 1, b)`: adds all of `a` to `b`.
`{ { 1, 2 }, { 3, 4 } }`: rows and columns, `m[i][j]`.
@ Tables: dictionaries
|local user = { name = "Ada", ["home town"] = "Rome" }
|user.age = 36                         -- adds or changes
|user["age"] = 37                      -- the same key
|user.name = nil                       -- removes
|if user.name == nil then print("missing") end
`t[k] = (t[k] or 0) + 1`: counts. `next(t) == nil`: is it empty?
A variable contains a reference: `b = a` doesn't copy the table, and `==` asks if it is the same one.
|local keys = {}                       -- keys in order
|for k in pairs({ b = 1, a = 2 }) do keys[#keys + 1] = k end
|table.sort(keys)
@ Classes with metatables
|local Animal = {}
|Animal.__index = Animal               -- where methods are
|
|function Animal.new(name)
|  return setmetatable({ name = name }, Animal)
|end
|function Animal:speak()               -- : passes self
|  return self.name .. " ..."
|end
|
|local Dog = setmetatable({}, { __index = Animal })
|Dog.__index = Dog
|function Dog.new(name)
|  return setmetatable(Animal.new(name), Dog)
|end
|function Dog:speak()
|  return Animal.speak(self) .. " Woof"
|end
|
|local d = Dog.new("Rex")
|print(d:speak())                      -- same as d.speak(d)
`__index`: where a missing key is looked for (a table or a function). `__newindex`: when a new key is written.
`__add`, `__sub`, `__mul`, `__eq`, `__lt`, `__le`, `__concat`, `__len`, `__call`, `__tostring`: what the operators, `#`, `()` and `print` do.
`getmetatable(t)`, `rawget(t, k)`, `rawset(t, k, v)`: the metatable, read and write without it.
@ Errors
|local ok, result = pcall(function()
|  error("broken")
|end)
|if not ok then print(result) end      -- file:line: broken
|
|local ok, message = pcall(error, { code = 5 })
|print(message.code)
`error("message")`, `error("message", 0)`: raises an error, without the line. `assert(x, "message")`: if `x` is false.
`xpcall(f, debug.traceback)`: also says where it came from.
`attempt to index a nil value (local 'x')`: the table is missing. `attempt to call a nil value`: the function is missing.
`attempt to perform arithmetic on a nil value`: a variable without a value, often a typo.
`'end' expected`: an `end` is missing.
@ Files
|local f = assert(io.open("a.txt", "w"))
|f:write("first\n", 42, "\n")
|f:close()
|
|for line in io.lines("a.txt") do print(line) end
|
|local f = io.open("a.txt")            -- nil if missing
|if f then
|  local all = f:read("a")
|  f:close()
|end
`"r"` reads, `"w"` writes a new file, `"a"` adds at the end, `"rb"` bytes. `f:read("l")`: a line, `f:read("n")`: a number.
`os.remove(p)`, `os.rename(a, b)`: delete, rename. `arg[1]`: first argument of the program.
@ Coroutines
|local numbers = coroutine.wrap(function()
|  for i = 1, 3 do coroutine.yield(i) end
|end)
|print(numbers(), numbers())           -- 1 2
|
|local co = coroutine.create(function(x)
|  local y = coroutine.yield(x * 2)
|  return x + y
|end)
|print(coroutine.resume(co, 5))        -- true 10
|print(coroutine.resume(co, 1))        -- true 6
|print(coroutine.status(co))           -- dead
@ Math, time, modules
`math.floor(x)`, `math.ceil(x)`, `math.abs(x)`, `math.sqrt(x)`, `math.max(a, b)`, `math.min(a, b)`, `math.pi`, `math.huge`.
`math.floor(x + 0.5)`: rounds. `math.tointeger(x)`, `math.type(x)`: integer or `nil`, `"integer"` or `"float"`.
`math.random()`, `math.random(6)`, `math.random(5, 10)`: in [0, 1), from 1 to 6, from 5 to 10.
`os.time()`, `os.clock()`, `os.date("%d/%m/%Y %H:%M")`, `os.date("*t").year`: seconds, time used, text, parts.
|local M = {}                          -- file shape.lua
|function M.area(w, h) return w * h end
|return M
`local shape = require("shape")`: runs `shape.lua` once and gives what it returns.
`load("return 1 + 1")()`: runs a string. `dofile("a.lua")`: runs a file.
% The main operations on tables
%: Operation ¦ List ¦ Dictionary ¦ String
%- Create ¦ { 1, 2 } ¦ { a = 1, ["b c"] = 2 } ¦ "abc"
%- How many ¦ #t ¦ ~count with `pairs`~ ¦ #s
%- Read ¦ t[i] ¦ t.a¶t[k] ¦ s:sub(i, i)
%- Change ¦ t[i] = x ¦ t[k] = x ¦ 
%- Add ¦ t[#t + 1] = x¶table.insert(t, i, x) ¦ t[k] = x ¦ s .. "d"
%- Remove ¦ table.remove(t, i) ¦ t[k] = nil ¦ s:gsub("a", "")
%- Contains? ¦ ~walk with `ipairs`~ ¦ t[k] ~= nil ¦ s:find("a", 1, true)
%- Sort ¦ table.sort(t) ¦ ~sort a list of the keys~ ¦ 
%- Walk ¦ for i, x in ipairs(t) ¦ for k, v in pairs(t) ¦ for c in s:gmatch(".")
%- To string ¦ table.concat(t, ",") ¦  ¦ 
"""##

    static let perl = ##"""
= Perl | 5.42 · runs in the app
@ Basics
|use strict;
|use warnings;
|use feature 'say';
|
|my $name = "Ada";
|say "Hello $name";
`use v5.36;`: turns on `strict`, `warnings`, `say` and the parameters of functions together.
`# comment`: until the end of the line. Every command ends with `;`.
`my $x = 5;`: a variable of this block. `our $x`: global. `use constant MAX => 10;`: can't be changed.
`$x` one value, `@a` a list, `%h` a dictionary. One item of them is one value: `$a[0]`, `$h{key}`.
`print $a, $b;`, `say $x;`, `printf "%.2f\n", $x;`: write, with a new line, with a format.
`my $line = <STDIN>; chomp $line;`: reads a line and removes the new line.
`+ - * /`, `%`, `**`, `int(7 / 2)`: `7 / 2` is `3.5`. `$x += 1`, `$x++`, `$s .= "a"`.
Numbers: `==`, `!=`, `<`, `>`, `<=`, `>=`, `<=>`. Strings: `eq`, `ne`, `lt`, `gt`, `le`, `ge`, `cmp`.
`&&`, `||`, `!` or `and`, `or`, `not`: logic. `$x // 5`: `5` if `$x` is `undef`. `$x //= 5`, `$x ||= 5`.
False: `undef`, `0`, `"0"`, `""` and an empty list. `defined $x`: is there a value?
Strings and numbers change by themselves: `"5" + 1` is `6`, `"5" . 1` is `51`.
@ Conditions and loops
|if ($a > $b) {
|    say "bigger";
|} elsif ($a == $b) {
|    say "equal";
|} else {
|    say "smaller";
|}
`say "ok" if $x > 0;`, `say "no" unless $x;`: on one line. `$cond ? $x : $y`: inside an expression.
|for my $i (1 .. 3) { say $i }
|for my $x ("a", "b") { say $x }
|for (my $i = 0; $i < 3; $i++) { say $i }
|say for 1 .. 3;                       # each item is $_
|
|my $n = 3;
|while ($n > 0) { $n-- }
|$n++ until $n == 3;
`last`: leaves the loop. `next`: next round. `redo`: the same again. `last OUTER`: leaves the loop with the label `OUTER:`.
Changing the variable of a `for` changes the item of the list.
@ Functions
|use v5.36;
|
|sub area ($w, $h = 1) {
|    return $w * $h;
|}
|sub total {                           # the older way
|    my @values = @_;
|    my $sum = 0;
|    $sum += $_ for @values;
|    return $sum;
|}
|sub minmax (@values) {
|    my @sorted = sort { $a <=> $b } @values;
|    return ($sorted[0], $sorted[-1]);
|}
|my ($low, $high) = minmax(5, 2, 8);
|say area(3), total(1, 2);
`@_`: the arguments; without `return` the last value is returned. `wantarray`: true if a list is expected.
`my $double = sub ($x) { $x * 2 };`, `$double->(4)`: a function in a variable. `\&area`: a reference to an existing one.
`state $n = 0;`: keeps its value between the calls.
@ Strings
`"Hi $name @list $h{key} \n"`: double quotes read variables. `'$x'`: single quotes don't. `"${name}s"`: where the name ends.
`q(…)`, `qq(…)`: like single and double quotes. `qw(a b c)`: a list of words.
`$a . $b`, `$s x 3`: joins, repeats. `length($s)`: how many characters.
`substr($s, 1, 3)`, `substr($s, 0, 1) = "J"`: a piece, change it. `reverse` on a string needs `scalar reverse $s`.
`index($s, $t)`, `rindex($s, $t)`: first and last position, or `-1`.
`uc $s`, `lc $s`, `ucfirst $s`: uppercase, lowercase, first letter.
`split /,/, $s`, `join ", ", @list`: pieces, joined. `split //, $s`: characters. `split " ", $s`: words.
`sprintf("%05.2f %s %-10s", $x, $s, $t)`: with a format. `ord($c)`, `chr(97)`: code of a character and back.
|my $text = <<~"END";
|    Hello,
|      more lines.
|    END
@ Patterns
`$s =~ /\d+/`, `$s !~ /\d+/`: matches, doesn't match. After options: `i` any case, `g` all, `x` spaces allowed, `s` the dot takes `\n`, `m` `^` and `$` for every line.
`my ($day, $month) = $s =~ /(\d+)-(\d+)/;`: takes the groups. Also `$1`, `$2` after a match.
`(?<year>\d{4})`, then `$+{year}`: groups with names. `my @all = $s =~ /\d+/g;`: all of them.
`$s =~ s/a/b/;`, `s/a/b/g`: replaces the first, all. `my $new = $s =~ s/a/b/gr;`: in a copy.
`s/(\d+)/$1 * 2/ge`: the new text is the result of code. `tr/a-z/A-Z/`: letter by letter; `$s =~ tr/a//` counts.
`\d` digit, `\w` letter, `\s` space, `\b` edge of a word, `+ * ? {2,4}`, `+?` as few as possible, `^ $`, `[abc]`, `(a|b)`.
|my $line = "Ada=36, Bo=20";
|while ($line =~ /(\w+)=(\d+)/g) {
|    print "$1 is $2\n";
|}
|(my $clean = "  hi  ") =~ s/^\s+|\s+$//g;      # trim
@ Lists
`my @a = (1, 2, 3);`, `my @a = (1 .. 5);`, `my @a;`: with values, from 1 to 5, empty.
`$a[0]`, `$a[-1]`, `@a[0, 1]`: first, last, more items. `$#a`: last index.
`scalar @a`: how many. In a condition or with a number, `@a` is already its size.
`push @a, $x`, `pop @a`, `unshift @a, $x`, `shift @a`: at the end, at the start.
`splice(@a, 1, 2, $x, $y)`: from 1 removes 2 items and puts others.
`my ($first, @rest) = @a;`: takes the values apart. `my @c = (@a, @b);`: joins two.
`reverse @a`, `sort @a`: new lists; `sort` goes by text. Numbers: `sort { $a <=> $b } @a`.
`map { $_ * 2 } @a`, `grep { $_ > 1 } @a`: change all, keep some.
`exists $a[5]`, `wantarray`, `each @a`: is it there; `while (my ($i, $x) = each @a)` index and value.
|my @people = (["Ada", 36], ["Bo", 20]);
|my @by_age = sort { $a->[1] <=> $b->[1] or $a->[0] cmp $b->[0] } @people;
# `use List::Util qw(sum max …);` ↘
`sum @a`, `max @a`, `min @a`, `first { … } @a`, `any { … } @a`, `all { … } @a`, `uniq @a`, `shuffle @a`, `reduce { $a + $b } @a`.
@ Dictionaries (hashes)
|my %age = (Ada => 36, Bo => 20);
|$age{Cleo} = 5;                       # adds or changes
|delete $age{Bo};
|for my $name (sort keys %age) {
|    print "$name is $age{$name}\n";
|}
`exists $h{k}`, `defined $h{k}`: is the key there, has it a value. `keys %h`, `values %h`: lists. `scalar keys %h`: how many.
`while (my ($k, $v) = each %h)`: pairs. `my %all = (%h, %g);`: joins two. `my %back = reverse %h;`: swaps keys and values.
`$count{$_}++ for @words;`: counts. `@h{qw(a b)}`: more values together.
`sort { $h{$b} <=> $h{$a} } keys %h`: keys by value, from the biggest. The order of `keys` changes every time.
@ References and structures
`\@a`, `\%h`, `\$x`: references. `[1, 2]`, `{ a => 1 }`: new list and dictionary, already as references.
`$r->[0]`, `$r->{k}`, `$r->@*`, `$r->%*`: an item, a key, the whole list, the whole dictionary (also `@$r`, `%$r`).
|my $user = {
|    name   => "Ada",
|    langs  => ["perl", "c"],
|};
|push $user->{langs}->@*, "lua";
|print $user->{langs}[0], scalar @{ $user->{langs} };
`ref($r)`: `"ARRAY"`, `"HASH"`, `"CODE"` or the name of a class.
`use Data::Dumper; print Dumper($user);`: shows everything inside.
@ Classes
|package Animal;
|sub new {
|    my ($class, %args) = @_;
|    return bless { name => $args{name}, age => 0 }, $class;
|}
|sub name  { $_[0]{name} }
|sub speak { "..." }
|
|package Dog;
|our @ISA = ("Animal");                # or: use parent 'Animal';
|sub speak {
|    my $self = shift;
|    return $self->SUPER::speak() . "Woof";
|}
|
|package main;
|my $d = Dog->new(name => "Rex");
|print $d->name, $d->speak;
--
|use v5.38;
|use feature 'class'; no warnings;
|
|class Point {                         # the new way
|    field $x :param = 0;
|    field $y :param = 0;
|    method sum { return $x + $y }
|}
|say Point->new(x => 1, y => 2)->sum;
@ Errors
|my $ok = eval {
|    die "broken\n";
|    1;
|};
|print "error: $@" unless $ok;
|
|use feature 'try'; no warnings;
|try {
|    die { code => 5 };
|} catch ($e) {
|    print "code $e->{code}\n";
|}
`die "message"`, `warn "message"`: stops with an error, only warns; without `\n` at the end they add the line.
`use Carp; croak "message";`: gives the line of who called the function.
`Global symbol "$x" requires explicit package name`: `my` is missing, or a typo.
`Use of uninitialized value`: the variable is `undef`. `Can't locate object method`: no method with that name.
@ Files
|open(my $out, ">", "a.txt") or die "a.txt: $!";
|print $out "first\nsecond\n";         # no comma after $out
|close $out;
|
|open(my $in, "<", "a.txt") or die $!;
|while (my $line = <$in>) {
|    chomp $line;
|    print "$. $line\n";                # $. is the line number
|}
|close $in;
`"<"` reads, `">"` writes a new file, `">>"` adds at the end, `"<:encoding(UTF-8)"` with accents. `my @lines = <$in>;`: all.
`-e $p`, `-f $p`, `-d $p`, `-s $p`: exists, file, folder, size. `unlink $p`, `rename $a, $b`, `mkdir $p`, `glob("*.txt")`.
`@ARGV`, `$0`, `%ENV`, `exit 1`: arguments, name of the program, environment, ends. `__DATA__`: text after the code, read with `<DATA>`.
@ Numbers, time, JSON
`abs`, `sqrt`, `int`, `sin`, `cos`, `exp`, `log`, `atan2(1, 1) * 4` (π). `use POSIX qw(floor ceil);`.
`int(rand(6)) + 1`: from 1 to 6. `hex("ff")`, `oct("0b101")`: other bases. `1_000_000`.
`time`, `my ($d, $m, $y) = (localtime)[3, 4, 5];`: seconds since 1970; month from 0, year from 1900. `sleep 1`.
`use Time::Piece; localtime->strftime("%d/%m/%Y")`: a date to text.
`use JSON::PP; encode_json($r)`, `decode_json($s)`: to JSON, from JSON.
# Special variables
`$_` the current item, `@_` the arguments, `$@` last error of `eval`, `$!` last error of a file, `$,` and `$\` what `print` adds between and after, `$/` end of a line when reading.
% The main operations on containers
%: Operation ¦ String ¦ List (@a) ¦ Hash (%h) ¦ Reference ($r)
%- Create ¦ my $s = "abc"; ¦ my @a = (1, 2); ¦ my %h = (a => 1); ¦ [1, 2]¶{ a => 1 }
%- How many ¦ length $s ¦ scalar @a ¦ scalar keys %h ¦ scalar @$r
%- Read ¦ substr($s, $i, 1) ¦ $a[$i] ¦ $h{k} ¦ $r->[$i]¶$r->{k}
%- Change ¦ substr($s, $i, 1) = "x" ¦ $a[$i] = $x ¦ $h{k} = $x ¦ $r->[$i] = $x
%- Add ¦ $s .= "d" ¦ push @a, $x ¦ $h{k} = $x ¦ push @$r, $x
%- Remove ¦ $s =~ s/a//g ¦ splice(@a, $i, 1) ¦ delete $h{k} ¦ delete $r->{k}
%- Contains? ¦ index($s, "a") >= 0 ¦ grep { $_ eq $x } @a ¦ exists $h{k} ¦ exists $r->{k}
%- Join two ¦ $s . $t ¦ (@a, @b) ¦ (%h, %g) ¦ [@$r, @$q]
%- Sort ¦  ¦ sort @a¶sort { $a <=> $b } @a ¦ sort keys %h ¦ sort @$r
%- Reverse ¦ scalar reverse $s ¦ reverse @a ¦  ¦ reverse @$r
%- Walk ¦ for (split //, $s) ¦ for my $x (@a) ¦ for my $k (keys %h) ¦ for my $x (@$r)
"""##

    static let php = ##"""
= PHP | 8.5 · runs in the app
@ Basics
|<?php
|declare(strict_types=1);      // no automatic changes of type
|
|$name = "Ada";
|echo "Hello $name\n";
Every variable starts with `$`, every command ends with `;`. A file with only PHP doesn't need `?>` at the end.
`// comment`, `# comment`, `/* comment */`: until the end of the line, on more lines.
`echo $a, $b;`: writes. `print_r($x)`, `var_dump($x)`: show an array, a value with its type.
`const MAX = 10;`, `define('MAX', 10);`: can't be changed; used without `$`.
`===`, `!==`: same value and type. Avoid `==`, which converts: `"1" == 1` is true. `<=>`: `-1`, `0` or `1`.
`&&`, `||`, `!`: and, or, not. `+ - * /`, `%`, `**` (power), `intdiv(7, 2)`: `7 / 2` is `3.5`.
`.`: joins strings. `$s .= "x"`, `$n += 1`, `$n++`: change a variable from its value.
`$a ?? $b`: `$b` if `$a` is missing or `null`. `$a ??= 1`: gives a value only then. `$o?->name`: `null` if `$o` is `null`.
False in a condition: `false`, `0`, `0.0`, `""`, `"0"`, `[]`, `null`.
# Types
`int`, `float`, `string`, `bool`, `array`, `object`, `null`: `gettype($x)` or `get_debug_type($x)` says which.
`(int) "12abc"`: `12`. `(float)`, `(string)`, `(bool)`, `(array)`: conversions.
`is_int($x)`, `is_string($x)`, `is_array($x)`, `is_numeric($x)`, `is_null($x)`: checks.
`isset($x)`: exists and isn't `null`. `empty($x)`: missing or false. `unset($x)`: removes it.
@ Conditions and loops
|if ($a > $b) {
|    echo "bigger";
|} elseif ($a === $b) {
|    echo "equal";
|} else {
|    echo "smaller";
|}
--
|for ($i = 0; $i < 3; $i++) echo $i;
|foreach (["a", "b"] as $x) echo $x;
|foreach (["Ada" => 36] as $name => $age) echo "$name $age";
|
|$n = 3;
|while ($n > 0) $n--;
|do { $n++; } while ($n < 3);
`$cond ? $x : $y`, `$x ?: $y`: a condition inside an expression, `$y` if `$x` is false.
`break`: leaves the loop (`break 2` leaves two). `continue`: next round.
|$kind = match (true) {
|    $n < 0 => "negative",
|    $n === 0, $n === 1 => "small",
|    default => "big",
|};
`match` compares with `===` and gives a value; without a case that fits it throws an error. `switch` compares with `==` and needs `break`.
`foreach ($list as &$x)`: changes the items; then `unset($x)`.
@ Functions
|function area(float $w, float $h = 1): float {
|    return $w * $h;
|}
|function sum(int ...$values): int {
|    return array_sum($values);
|}
|function find(int $id): ?string { return null; }   // or null
|function show(int|string $x): void { echo $x; }
|
|area(3);
|area(h: 2, w: 3);             // with the names
|sum(...[1, 2, 3]);            // the items of an array
--
|$limit = 10;
|$small = fn($x) => $x < $limit;             // sees $limit
|$add = function ($x) use (&$limit) { $limit += $x; };
|$upper = strtoupper(...);                   // an existing one
A function doesn't see the variables outside: pass them, or use `global $x;`. `static $n = 0;`: keeps its value.
`$s |> trim(...) |> strtoupper(...)`: passes the value from one function to the next (from 8.5).
`function f(array &$list)`: changes the original.
|function countdown(int $n) {
|    while ($n > 0) yield $n--;
|}
|foreach (countdown(3) as $n) echo $n;       // 321
@ Strings
`"Hi $name {$a['key']} \n"`: double quotes read variables and `\n`. `'$x'`: single quotes don't.
|$text = <<<END
|    Hello $name,
|      more lines.
|    END;
`strlen($s)`, `mb_strlen($s)`: bytes, characters. For accents use the functions with `mb_`: `mb_strtoupper`, `mb_substr`, `mb_str_split`.
`$s[0]`, `$s[-1]`: first and last byte.
`substr($s, 1, 3)`: 3 characters from the second. `strpos($s, $t)`: position, or `false`: check it with `===`.
`str_contains($s, $t)`, `str_starts_with($s, $t)`, `str_ends_with($s, $t)`: `true` or `false`.
`str_replace($a, $b, $s)`: replaces all. `substr_count($s, $t)`: how many.
`strtoupper($s)`, `strtolower($s)`, `ucfirst($s)`, `ucwords($s)`: uppercase, lowercase, first letter, of every word.
`trim($s)`, `ltrim($s)`, `rtrim($s, "/")`: without spaces, or without those characters.
`explode(",", $s)`, `implode(", ", $list)`: pieces, joined. `str_split($s, 2)`: pieces of 2.
`str_pad($s, 5, "0", STR_PAD_LEFT)`, `str_repeat($s, 3)`, `strrev($s)`: fill, repeat, reverse.
`sprintf("%05.2f %s %d", $x, $s, $n)`, `printf(…)`: with a format. `number_format($x, 2, ",", ".")`: `1.234,50`.
`htmlspecialchars($s)`: always, for text shown in a web page.
# Patterns
`preg_match('/(\d+)-(\w+)/', $s, $m)`: `1` if it matches; the groups are in `$m[1]`, `$m[2]`.
`preg_match_all('/\d+/', $s, $m)`: all, in `$m[0]`. `preg_replace('/\s+/', ' ', $s)`: replaces. `preg_split('/[,;]/', $s)`.
@ Arrays
`[1, 2, 3]`: a list. `["name" => "Ada", "age" => 36]`: with keys. They are the same type and keep the order.
`$a[] = $x;`: adds at the end. `$a["k"] = $x;`: adds or changes. `unset($a["k"]);`: removes.
`$a[0]`, `$a["k"]`, `$a[array_key_last($a)]`: read. If the key is missing there is a warning and `null`: use `$a["k"] ?? 0`.
`array_first($a)`, `array_last($a)`: first and last value (from 8.5). `count($a)`: how many. `isset($a["k"])`, `array_key_exists("k", $a)`: is the key there (the second also with `null`).
`in_array($x, $a, true)`, `array_search($x, $a, true)`: is the value there, its key or `false`.
`[...$a, ...$b]`, `array_merge($a, $b)`: a new one from two. `$a + $b`: keeps the keys of `$a`.
`[$x, $y] = [1, 2];`, `["name" => $n] = $user;`: takes the values apart.
`array_push($a, $x)`, `array_pop($a)`, `array_unshift($a, $x)`, `array_shift($a)`: at the end, at the start.
`array_slice($a, 1, 2)`, `array_splice($a, 1, 2, [$x])`: a piece, remove and insert.
`array_keys($a)`, `array_values($a)`, `array_flip($a)`, `array_combine($k, $v)`: keys, values, swapped, from two lists.
`array_unique($a)`, `array_reverse($a)`, `array_sum($a)`, `max($a)`, `min($a)`, `range(1, 10)`, `array_fill(0, 5, 0)`.
`array_diff($a, $b)`, `array_intersect($a, $b)`: in the first only, in both. `array_column($rows, "name")`: one field of every row.
`array_chunk($a, 2)`, `shuffle($a)`, `array_rand($a)`, `compact("x", "y")`: groups of 2, shuffle, random key, from variables.
# With a function for every item
|$names = ["Ada", "Bo", "Cleo"];
|$long = array_filter($names, fn($n) => strlen($n) > 2);
|$upper = array_map(fn($n) => strtoupper($n), $names);
|$letters = array_reduce($names, fn($sum, $n) => $sum + strlen($n), 0);
`array_filter` keeps the old keys: `array_values(…)` starts again from 0.
# Sort (in place)
`sort($a)`, `rsort($a)`: by value, new keys. `asort($a)`, `arsort($a)`: by value, keeping the keys. `ksort($a)`, `krsort($a)`: by key.
`usort($people, fn($a, $b) => $a["age"] <=> $b["age"])`: by a field. With `[$b["age"], $a["name"]] <=> [$a["age"], $b["name"]]` by two.
@ Classes
|abstract class Animal {
|    private static int $count = 0;
|    const LEGS = 4;
|
|    public function __construct(        // creates the properties
|        public readonly string $name,
|        protected int $age = 0,
|    ) {
|        self::$count++;
|    }
|    abstract public function speak(): string;
|    public static function count(): int { return self::$count; }
|    public function __toString(): string { return $this->name; }
|}
|
|class Dog extends Animal {
|    public function speak(): string { return "Woof $this->age"; }
|}
|
|$d = new Dog("Rex", 3);
|echo $d->name, $d->speak(), Dog::LEGS, Animal::count();
`public`, `protected`, `private`: everybody, also the children, only this class. `parent::__construct($name)`: the one of the parent.
`readonly`: given once. `final`: can't be extended or replaced. `clone $d`: a copy.
`$a === $b`: the same object. `$a == $b`: same class and same values.
|interface Shape { public function area(): float; }
|trait Named {                       // code shared by classes
|    public string $label = "";
|    public function label(): string { return "[$this->label]"; }
|}
|class Square implements Shape {
|    use Named;
|    public function __construct(private float $side) {}
|    public function area(): float { return $this->side ** 2; }
|}
|enum Color: string {
|    case Red = "r";
|    case Blue = "b";
|    public function title(): string { return ucfirst($this->name); }
|}
|Color::from("r");                   // Color::Red
|Color::tryFrom("x");                // null
`namespace App;`, `use App\Models\User;`: give a name to the group, take a class from another one.
`__get($name)`, `__set`, `__call`, `__invoke`: what happens for a missing property, a missing method, `$o()`.
@ Errors
|try {
|    throw new InvalidArgumentException("wrong");
|} catch (TypeError | ValueError $e) {
|    echo "type";
|} catch (Exception $e) {
|    echo $e->getMessage(), " line ", $e->getLine();
|} finally {
|    echo "always";
|}
`class MyError extends Exception {}`: your own error. `Throwable`: catches everything, also `Error`.
`Undefined variable $x`, `Undefined array key "k"`: warnings: the program goes on with `null`.
`Call to a member function f() on null`: the object is missing. `DivisionByZeroError`, `TypeError`: division by zero, wrong type.
`syntax error, unexpected …`: often a `;` or a bracket is missing on the line before.
@ Files, JSON, dates
`file_get_contents($p)`, `file_put_contents($p, $s)`: read, write everything. `FILE_APPEND` as third argument: adds at the end.
`file($p, FILE_IGNORE_NEW_LINES)`: array of the lines.
|$f = fopen("a.txt", "w");
|fwrite($f, "first\nsecond\n");
|fclose($f);
|
|$f = fopen("a.txt", "r");
|while (($line = fgets($f)) !== false) echo trim($line);
|fclose($f);
`fgets(STDIN)`, `readline("Name: ")`: a line from the keyboard. `$argv`: the arguments. `exit(1);`: ends.
`file_exists($p)`, `is_dir($p)`, `mkdir($p)`, `unlink($p)`, `scandir($p)`, `glob("*.txt")`, `basename($p)`, `__DIR__`.
`require "file.php";`, `require_once`, `include`: run another file: stop if missing, only once, only a warning.
`json_encode($x, JSON_PRETTY_PRINT)`, `json_decode($s, true)`: to JSON, from JSON as an array.
`date("d/m/Y H:i")`, `time()`, `strtotime("+1 week")`: now as text, seconds since 1970, from words.
`new DateTimeImmutable("2026-12-25")`: `->modify("+7 days")`, `->format("Y-m-d")`, `->diff($other)->days`.
# Numbers
`round($x, 2)`, `floor($x)`, `ceil($x)`, `abs($x)`, `sqrt($x)`, `max($a, $b)`, `min($a, $b)`, `M_PI`, `PHP_INT_MAX`.
`random_int(1, 6)`: from 1 to 6. `base_convert("ff", 16, 2)`, `dechex($n)`, `bindec($s)`: change of base.
@ Web page and database
`$_GET["q"] ?? ""`, `$_POST["name"] ?? ""`, `$_SESSION`, `$_COOKIE`, `$_SERVER["REQUEST_METHOD"]`: what comes from the browser (needs a web server).
`<?= htmlspecialchars($name) ?>`: writes a value in the HTML. `header("Location: /home"); exit;`: goes to another page.
`password_hash($s, PASSWORD_DEFAULT)`, `password_verify($s, $hash)`: keep and check a password.
|$db = new PDO("sqlite::memory:");
|$db->exec("CREATE TABLE user (id INTEGER PRIMARY KEY, name TEXT)");
|
|$q = $db->prepare("INSERT INTO user (name) VALUES (?)");
|$q->execute([$name]);           // never put values in the text
|
|$rows = $db->query("SELECT * FROM user")->fetchAll(PDO::FETCH_ASSOC);
% The functions for lists and strings
%: Operation ¦ string ¦ array (list) ¦ array (with keys)
%- Create ¦ $s = "abc"; ¦ $a = [1, 2]; ¦ $m = ["k" => 1];
%- How many ¦ strlen($s) ¦ count($a) ¦ count($m)
%- Read ¦ $s[0] ¦ $a[0] ¦ $m["k"] ?? null
%- Add ¦ $s .= "d"; ¦ $a[] = $x; ¦ $m["k"] = $x;
%- Remove ¦ str_replace("a", "", $s) ¦ array_splice($a, $i, 1); ¦ unset($m["k"]);
%- Contains? ¦ str_contains($s, "a") ¦ in_array($x, $a, true) ¦ isset($m["k"])
%- Find the position ¦ strpos($s, "a") ¦ array_search($x, $a, true) ¦ array_search($x, $m, true)
%- A piece ¦ substr($s, 1, 2) ¦ array_slice($a, 1, 2) ¦ array_slice($m, 1, 2)
%- Join two ¦ $s . $t ¦ [...$a, ...$b] ¦ [...$m, ...$n]
%- Sort ¦  ¦ sort($a); ¦ ksort($m);¶asort($m);
%- Reverse ¦ strrev($s) ¦ array_reverse($a) ¦ array_reverse($m)
%- To the other type ¦ str_split($s)¶explode(",", $s) ¦ implode(",", $a) ¦ http_build_query($m)
"""##

    static let python = ##"""
= Python | 3.12 · runs in the app
@ Legend (names used here)
`s`, `s1`: string
`a`, `b`: integer or float
`i`, `j`, `k`, `n`: integer
`x`: any value
`l`, `l1`: list
`d`: dictionary
`t`, `t1`: set
`u`: tuple
`seq`: sequence (list, tuple, string)
`cont`: container (list, tuple, string, set, dict)
`f`: function or open file
@ Basics
`x = 5`: a variable has no declared type; `x, y = 1, 2` assigns two at once, `x, y = y, x` swaps them.
`# comment`: until the end of the line. A string in `"""` as the first line documents a function or a module.
`print(x, x, sep=" ", end="\n")`: writes the values; `sep` goes between them, `end` after the last one.
`input(s)`: shows `s` and returns the line typed, always as a string.
`type(x)`: the type of `x`. `isinstance(x, int)`: `True` if `x` has that type.
`None`: “no value”; test it with `x is None`.
`+ - * /`, `//` (integer division), `%` (remainder), `**` (power). `x += 1` updates a variable.
`== != < <= > >=`, `and`, `or`, `not`. Comparisons chain: `0 <= x < 10`.
False in a condition: `False`, `None`, `0`, `""` and every empty container.
# Convert
`int(s)`: string to integer; also cuts the decimals of a float. Raises `ValueError`. `int(s, 2)` reads base 2.
`float(s)`: string to float. Raises `ValueError`.
`str(x)`: any value to string. `repr(x)`: the way it is written in code.
`bool(x)`: `True` or `False`.
@ Conditions and loops
|if a > b:
|    print("bigger")
|elif a == b:
|    print("equal")
|else:
|    print("smaller")
`x if cond else y`: a condition inside an expression.
|for i in range(3):          # 0, 1, 2
|    print(i)
|for i, x in enumerate(["a", "b"], start=1):
|    print(i, x)
|for x, y in zip([1, 2], ["a", "b"]):
|    print(x, y)
|while True:
|    break
`range(i, j, k)`: integers from `i` (included, default `0`) to `j` (excluded) with step `k` (default `1`).
`enumerate(seq)`: pairs (index, value). `enumerate(seq, start=1)` counts from 1.
`zip(seq, seq)`: walks more sequences together and stops at the shortest; `strict=True` raises `ValueError` if they differ.
`reversed(seq)`: walks from the end.
`break`: leaves the loop. `continue`: next round. `else:` after a loop runs if there was no `break`.
|match command.split():
|    case ["go", place]:
|        print("going to", place)
|    case ["stop" | "quit"]:
|        print("bye")
|    case _:
|        print("unknown")
@ Functions
|def area(width, height=1, *, unit="cm"):
|    """Area of a rectangle."""
|    return f"{width * height} {unit}²"
|
|area(3, 4)              # '12 cm²'
|area(3, unit="m")       # '3 m²'
`def f(*args, **kwargs)`: `args` is a tuple with the extra values, `kwargs` a dictionary with the extra named ones.
`f(*l, **d)`: unpacks a list and a dictionary into the arguments.
`return a, b`: returns a tuple; `x, y = f()` takes it apart. Without `return` the result is `None`.
`lambda x: x * 2`: a small function without a name.
`global x` / `nonlocal x`: assigns a variable of the module / of the function around.
`def f(n: int) -> str:`: type hints. Python doesn't check them, editors do.
A default like `l=[]` is created once and shared by all the calls: use `l=None` and create the list inside.
# Generators and decorators
|def countdown(n):
|    while n > 0:
|        yield n
|        n -= 1
|
|list(countdown(3))      # [3, 2, 1]
--
|from functools import wraps
|
|def log(f):
|    @wraps(f)
|    def inner(*args):
|        print("calling", f.__name__)
|        return f(*args)
|    return inner
|
|@log
|def double(x):
|    return x * 2
@ Numbers
`abs(a)`: |a|
`round(a)`, `round(a, n)`: rounds to the nearest integer or to `n` decimals. A half goes to the even number: `round(2.5)` is `2`.
`divmod(a, b)`: the pair `(a // b, a % b)`.
`pow(a, b)`: power, like `a ** b`; `pow(a, b, n)` gives the remainder by `n`.
`0b101`, `0o17`, `0xff`, `1_000_000`, `1e-3`: ways to write numbers. `bin(n)`, `hex(n)`: as a string.
Integers have no limit; floats have about 16 digits, so `0.1 + 0.2 != 0.3`.
`& | ^ ~ << >>`: operations on bits.
# `import math` ↘
`math.sqrt(a)`: square root. Raises `ValueError` if `a < 0`.
`math.floor(a)`: the integer below. 
`math.ceil(a)`: the integer above.
`math.trunc(a)`: cuts the decimals.
`math.sin(a)`: sine, with the angle in radians.
`math.cos(a)`: cosine, with the angle in radians.
`math.tan(a)`: tangent, with the angle in radians.
`math.atan2(y, x)`: the angle of the point (x, y), in radians.
`math.radians(a)`: degrees to radians.
`math.degrees(a)`: radians to degrees.
`math.exp(a)`: e to the power `a`.
`math.log(a)`, `math.log(a, b)`: natural logarithm, or in base `b`. Raises `ValueError` if `a <= 0`.
`math.log10(a)`: logarithm in base 10.
`math.hypot(a, b)`: length of the hypotenuse.
`math.factorial(n)`: n!
`math.gcd(a, b)`: greatest common divisor.
`math.isclose(a, b, rel_tol=1e-9, abs_tol=0)`: `True` if two floats are nearly equal.
`math.pi`, `math.e`, `math.inf`: constants.
# `import random` ↘
`random.random()`: a float in [0, 1).
`random.randint(i, j)`: an integer from `i` to `j`, both included.
`random.uniform(a, b)`: a float between `a` and `b`.
`random.choice(seq)`: one item of the sequence.
`random.sample(seq, n)`: a list of `n` different items.
`random.shuffle(l)`: shuffles the list in place.
`random.seed(n)`: the same numbers at every run.
@ Strings
`"abc"`, `'abc'`: the same. `"""…"""`: on more lines. `r"\n"`: backslashes stay as they are. Strings never change: every method returns a new one.
`len(s)`: number of characters.
`s[i]`, `s[-1]`, `s[i:j]`, `s[::-1]`: a character, the last one, a piece, reversed.
`s + s1`, `s * n`: joins, repeats.
`s1 in s`: `True` if `s` contains `s1`.
`s.lower()` / `s.upper()`: lowercase / uppercase copy.
`s.capitalize()`: first letter uppercase, the others lowercase.
`s.title()`: first letter of every word uppercase.
`s.strip()` / `s.strip(s1)`: removes spaces and new lines (or the characters of `s1`) from both ends.
`s.lstrip()` / `s.rstrip()`: the same, only at the start / only at the end.
`s.removeprefix(s1)` / `s.removesuffix(s1)`: removes `s1` from the start / the end, if it is there.
`s.replace(s1, s2)` / `s.replace(s1, s2, n)`: replaces every `s1` with `s2`, or only the first `n`.
`s.find(s1)` / `s.find(s1, i, j)`: first index of `s1`, or `-1`. With `i` and `j` it looks only in that part.
`s.rfind(s1)`: last index of `s1`, or `-1`.
`s.index(s1)`: like `find`, but raises `ValueError` if `s1` isn't there.
`s.count(s1)`: how many times `s1` appears.
`s.startswith(s1)` / `s.endswith(s1)`: `True` if `s` starts / ends with `s1`.
`s.isdigit()`: `True` if there are only digits, and at least one.
`s.isalpha()`: `True` if there are only letters, and at least one.
`s.isalnum()`: `True` if there are only letters or digits, and at least one.
`s.isspace()`: `True` if there are only spaces, tabs and new lines, and at least one.
`s.islower()` / `s.isupper()`: `True` if all the letters are lowercase / uppercase, and there is at least one.
`s.ljust(n)` / `s.rjust(n)`: fills with spaces up to `n` characters, with the text on the left / right.
`s.center(n)`: fills with spaces on both sides up to `n` characters.
`s.zfill(n)`: fills with zeros on the left up to `n` characters.
`ord(s)`: Unicode code of a character.
`chr(n)`: the character with that code.
# Strings and lists
`s.split()` / `s.split(sep, maxsplit=n)`: list of the pieces between the separators; without `sep`, the words.
`s.rsplit(sep, maxsplit=n)`: like `split`, starting from the right.
`s.partition(sep)`: tuple with the part before, the separator and the part after.
`s.splitlines()`: list of the lines, without `\n`.
`s.join(l)`: one string with the strings of `l`, separated by `s`.
# Formatted strings `f"{x:fmt}"`
`f"{x}"`: the value. `f"{x = }"`: also its name, useful to look for errors.
`f"{a:.2f}"`: two decimals. `f"{a:,}"`: commas for the thousands. `f"{a:.1%}"`: percentage.
`f"{n:5d}"`, `f"{n:05d}"`: at least 5 characters, filled with spaces or zeros.
`f"{s:<10}"`, `f"{s:^10}"`, `f"{s:>10}"`: left, center, right in 10 characters.
`f"{n:b}"`, `f"{n:x}"`, `f"{a:e}"`: binary, hexadecimal, scientific.
@ Lists
`[]`, `[1, 2, 3]`: empty list, list with values.
`list(cont)`: new list with the items of a container.
`l[i]`, `l[-1]`: an item, the last one. Raises `IndexError` if it doesn't exist.
`l[i:j]`, `l[i:j:k]`: new list from `i` (included) to `j` (excluded), with step `k`.
`l[i] = x`: changes an item. `del l[i]`: removes it.
`l + l1`, `l * n`: new list, joined or repeated.
`x in l`: `True` if the list contains `x`.
`l.append(x)`: adds `x` at the end.
`l.extend(l1)`: adds all the items of `l1` at the end.
`l.insert(i, x)`: puts `x` at position `i`.
`l.pop()` / `l.pop(i)`: removes the last item (or item `i`) and returns it.
`l.remove(x)`: removes the first `x`. Raises `ValueError` if it isn't there.
`l.clear()`: removes everything.
`l.index(x)`: position of the first `x`. Raises `ValueError` if it isn't there.
`l.count(x)`: how many times `x` appears.
`l.reverse()`: reverses the list in place.
`l.sort()` / `l.sort(key=f, reverse=True)`: sorts in place, by the value of `f` for each item.
`l.copy()`: a new list with the same items.
`a, *rest = l`: the first item and all the others.
# Comprehensions
`[x * 2 for x in l]`: a new list from another one.
`[x for x in l if x > 0]`: only the items that pass the test.
`{k: v for k, v in d.items()}`, `{x for x in l}`: the same for dictionaries and sets.
`(x * 2 for x in l)`: one at a time, without creating the list.
# Functions for every container
`len(cont)`: number of items.
`sum(cont)`: sum of the numbers.
`min(cont)` / `max(cont)`: smallest / biggest item; `key=f` compares by the value of `f`.
`sorted(cont)`: new sorted list, with the options `key` and `reverse`.
`any(cont)`: `True` if at least one item is true.
`all(cont)`: `True` if all the items are true.
`map(f, cont)`: applies `f` to every item. `list(map(int, s.split()))` reads the numbers of a line.
`filter(f, cont)`: only the items for which `f` is true.
|people = [{"name": "Ada", "age": 36}, {"name": "Bo", "age": 20}]
|people.sort(key=lambda p: p["age"])
|oldest = max(people, key=lambda p: p["age"])
|people.sort(key=lambda p: (-p["age"], p["name"]))
@ Tuples
`()`, `(1, 2)`, `(1,)`: empty, with values, with only one (the comma is needed).
`u[i]`, `u + u1`, `x in u`, `len(u)`: like lists, but a tuple never changes, so it can be a key of a dictionary.
`u.index(x)`: position of `x`. Raises `ValueError` if it isn't there.
`u.count(x)`: how many times `x` appears.
`x, y = u`: takes the values apart.
@ Sets
`set()`, `{1, 2}`: empty set (`{}` is a dictionary), set with values. No duplicates and no order.
`set(cont)`: the different items of a container.
`x in t`: much faster than in a list.
`t.add(x)`: adds `x`, if it isn't there.
`t.discard(x)`: removes `x`, if it is there.
`t.remove(x)`: like `discard`, but raises `KeyError` if it isn't there.
`t.update(t1)`: adds the items of `t1`.
`t.union(t1)` or `t | t1`: items of one or the other.
`t.intersection(t1)` or `t & t1`: items of both.
`t.difference(t1)` or `t - t1`: items of `t` that aren't in `t1`.
`t.symmetric_difference(t1)` or `t ^ t1`: items of only one of the two.
`t.issubset(t1)` or `t <= t1`: `True` if `t1` has all the items of `t`.
`t.issuperset(t1)` or `t >= t1`: `True` if `t` has all the items of `t1`.
`t.isdisjoint(t1)`: `True` if they have nothing in common.
@ Dictionaries
`{}`, `{"a": 1, "b": 2}`: empty, with values. The items keep the order of insertion.
`dict(cont)`: dictionary from a list of pairs. `dict(a=1, b=2)`: from names.
`d[k]`: the value of the key. Raises `KeyError` if it isn't there.
`d[k] = x`: adds the key or changes its value. `del d[k]`: removes it.
`k in d`: `True` if the key exists.
`d.get(k)` / `d.get(k, x)`: the value, or `None` (or `x`) if the key isn't there.
`d.setdefault(k, x)`: the value; if the key isn't there, first adds it with `x`.
`d.pop(k)` / `d.pop(k, x)`: removes the key and returns its value.
`d.update(d1)`: adds the items of `d1`, replacing the equal keys. `d | d1`: the same in a new dictionary.
`d.keys()`: the keys.
`d.values()`: the values.
`d.items()`: the pairs (key, value).
|counts = {}
|for letter in "banana":
|    counts[letter] = counts.get(letter, 0) + 1
|for key, value in sorted(counts.items()):
|    print(key, value)
# `import collections` ↘
`collections.Counter(cont)`: a dictionary with how many times each item appears.
`c.most_common(n)`: the `n` most frequent items of a `Counter`.
`collections.defaultdict(list)`: a missing key is created with an empty list.
`collections.deque(cont)`: a list that is fast at both ends (`appendleft`, `popleft`).
`collections.namedtuple("Point", "x y")`: a tuple whose items have names.
# `import copy` ↘
`copy.copy(x)`: new container with the same items inside.
`copy.deepcopy(x)`: also copies the items, and what they contain.
@ Classes
|class Animal:
|    count = 0                  # shared by all the objects
|
|    def __init__(self, name):
|        self.name = name       # one for each object
|        Animal.count += 1
|
|    def speak(self):
|        return "..."
|
|    def __str__(self):         # used by print and str
|        return self.name
|
|class Dog(Animal):
|    def __init__(self, name, age):
|        super().__init__(name)
|        self.age = age
|
|    def speak(self):
|        return "Woof"
`__repr__`, `__eq__`, `__lt__`, `__len__`, `__add__`, `__getitem__`, `__iter__`, `__call__`: what `repr`, `==`, `<`, `len`, `+`, `[]`, `for` and `()` do.
`@property`: a method read like a variable. `@name.setter`: runs when it is assigned.
`@classmethod`: receives the class (`cls`). `@staticmethod`: receives nothing.
`_name`: by convention, not to be used from outside.
`hasattr(x, s)` / `getattr(x, s, default)`: looks for an attribute by its name.
|from dataclasses import dataclass
|from enum import Enum
|
|@dataclass
|class Point:                   # __init__, __repr__ and == ready
|    x: float
|    y: float = 0
|
|class Color(Enum):
|    RED = 1
|    BLUE = 2
@ Errors
|try:
|    n = int("x")
|except ValueError as e:
|    print("not a number:", e)
|except (KeyError, IndexError):
|    print("not found")
|else:
|    print("no error")
|finally:
|    print("always")
`raise ValueError("message")`: raises an error. `raise` alone, in `except`: raises the same one again.
`class MyError(Exception): pass`: your own error.
`assert cond, "message"`: raises `AssertionError` if the condition is false.
# Common errors
`ValueError`: right type, wrong value, e.g. `int("x")`.
`TypeError`: wrong type, e.g. `"a" + 1`.
`NameError`: the name doesn't exist (a typo, or not assigned yet).
`IndexError`: index outside the sequence.
`KeyError`: key that isn't in the dictionary.
`AttributeError`: the object has no such method or attribute.
`ZeroDivisionError`: division by zero.
`FileNotFoundError`, `PermissionError`: a file is missing or can't be opened (both are `OSError`).
`ModuleNotFoundError`: the module isn't installed.
`RecursionError`: a function calls itself too many times.
`SyntaxError`, `IndentationError`: the code isn't written correctly.
@ Files
|with open("a.txt", "w", encoding="utf-8") as f:
|    f.write("first line\n")
|
|with open("a.txt", encoding="utf-8") as f:
|    for line in f:
|        print(line.rstrip("\n"))
`open(s, mode, encoding="utf-8")`: `"r"` reads, `"w"` writes a new file, `"a"` adds at the end, `"x"` only if it doesn't exist, `"rb"` / `"wb"` bytes. Raises `OSError`. `with` closes the file by itself.
`f.read()`: the whole file in one string.
`f.readline()`: the next line with its `\n`; `""` at the end of the file.
`f.readlines()`: list of all the lines.
`f.write(s)`: writes the string, without adding `\n`.
`f.close()`: closes the file, when `with` isn't used.
`print(x, file=f)`: like `print`, but in the file.
# `from pathlib import Path` ↘
`Path("dir") / "a.txt"`: joins the parts of a path.
`p.read_text()` / `p.write_text(s)`: reads / writes the whole file.
`p.exists()`: `True` if it exists.
`p.is_file()` / `p.is_dir()`: `True` if it is a file / a folder.
`p.mkdir(parents=True, exist_ok=True)`: creates the folder.
`p.glob("*.py")`: the files that match.
`p.iterdir()`: everything in the folder.
`p.unlink()`: deletes the file.
`p.name`, `p.stem`, `p.suffix`, `p.parent`: name, name without extension, extension, folder.
# `import json` ↘
`json.loads(s)`: JSON text to Python values.
`json.dumps(x, indent=2)`: Python values to JSON text.
`json.load(f)`: reads an open file.
`json.dump(x, f)`: writes in an open file.
# `import csv` ↘
`csv.reader(f)`: each line as a list of strings.
`csv.DictReader(f)`: each line as a dictionary, with the names of the first line as keys.
`csv.writer(f)`: writes lists with `writerow(l)` and `writerows(l)`.
`csv.DictWriter(f, fieldnames=l)`: writes dictionaries; call `writeheader()` first.
Open CSV files with `newline=""`; for another separator, `delimiter=";"`.
@ Standard library
# `import re` ↘
`re.search(s1, s)`: first place where the pattern `s1` matches, or `None`.
`re.fullmatch(s1, s)`: only if the whole string matches.
`re.findall(s1, s)`: list of all the matches.
`re.sub(s1, s2, s)`: replaces every match with `s2`.
`re.split(s1, s)`: splits where the pattern matches.
`m.group()` / `m.group(n)`: the text found / the text in the brackets number `n`.
`\d` digit, `\w` letter, digit or `_`, `\s` space, `.` any character, `[abc]` one of these, `[^abc]` none of these.
`*` zero or more, `+` one or more, `?` zero or one, `{2,4}` from 2 to 4, `^` start, `$` end, `a|b` one or the other.
# `import datetime` ↘
`datetime.datetime.now()`: date and time of now. `datetime.date.today()`: only the date.
`datetime.date(2026, 12, 25)`: a date, with `year`, `month`, `day` and `weekday()` (Monday is `0`).
`datetime.timedelta(days=7)`: a length of time, to add or subtract.
`x.strftime("%d/%m/%Y %H:%M")`: a date to text. `datetime.datetime.strptime(s, "%d/%m/%Y")`: text to a date.
# `import itertools` ↘
`itertools.product(l, l1)`: all the pairs.
`itertools.permutations(l, n)`: all the ordered groups of `n`.
`itertools.combinations(l, n)`: all the groups of `n`, without order.
`itertools.chain(l, l1)`: one after the other.
`itertools.groupby(l, key=f)`: groups the items next to each other with the same key (sort first).
# Others
`time.sleep(a)`: waits `a` seconds. `time.perf_counter()`: a clock to measure how long something takes.
`os.getcwd()`: the current folder. `os.listdir(s)`: the names in a folder.
`sys.argv`: the arguments of the program. `sys.exit()`: ends it.
`statistics.mean(l)`: average. `statistics.median(l)`: median. `statistics.stdev(l)`: standard deviation.
`functools.lru_cache`: decorator that remembers the results of a function.
`if __name__ == "__main__":`: runs only when the file is started, not when it is imported.
`pip install name`: in the terminal, installs a package.
% The main operations on containers
%: Operation ¦ str ¦ list ¦ tuple ¦ set ¦ dict
%- Create ¦ "abc" ¦ [a, b] ¦ (a, b) ¦ {a, b} ¦ {a: x, b: y}
%- Create empty ¦ "" ¦ [] ¦ () ¦ set() ¦ {}
%- Read an item ¦ s[i] ¦ l[i] ¦ u[i] ¦  ¦ d[k]¶d.get(k, x)
%- Change an item ¦  ¦ l[i] = x ¦  ¦  ¦ d[k] = x
%- Add an item ¦ s + "x" ¦ l.append(x)¶l.insert(i, x) ¦ u + (x,) ¦ t.add(x) ¦ d[k] = x
%- Join two ¦ s + s1 ¦ l + l1¶l.extend(l1) ¦ u + u1 ¦ t | t1¶t.update(t1) ¦ d | d1¶d.update(d1)
%- Contains? ¦ s1 in s ¦ x in l ¦ x in u ¦ x in t ¦ k in d¶x in d.values()
%- Find the position ¦ s.find(s1)¶s.index(s1) ¦ l.index(x) ¦ u.index(x) ¦  ¦ 
%- Remove by position or key ¦  ¦ l.pop(i)¶del l[i] ¦  ¦  ¦ d.pop(k)¶del d[k]
%- Remove by value ¦ s.replace(s1, "") ¦ l.remove(x) ¦  ¦ t.remove(x)¶t.discard(x) ¦ 
%- Sort in place ¦  ¦ l.sort() ¦  ¦  ¦ 
%- Sorted copy (a list) ¦ sorted(s) ¦ sorted(l) ¦ sorted(u) ¦ sorted(t) ¦ sorted(d)¶sorted(d.items())
"""##

    static let r = ##"""
= R | 4.6 · runs in the app
@ Basics
|name <- "Ada"
|cat("Hello", name, "\n")
|print(c(1, 2, 3))
`x <- 5`: gives a value (`=` works too). `# comment`: until the end of the line.
`print(x)`, `cat(a, b, "\n")`: shows a value, writes text. In the console the name alone is enough.
Everything is a vector: one number is a vector of length 1, and operations work on all the items together.
`+ - * /`, `^` (power), `%/%` (integer division), `%%` (remainder), `%*%` (product of matrices).
`== != < <= > >=`, `&`, `|`, `!`: item by item. `&&`, `||`: for one value, in `if`.
`5L` integer, `1.5` numeric, `"a"` character, `TRUE` / `FALSE` logical, `2+1i` complex. `class(x)`, `typeof(x)`, `str(x)`: what it is.
`NA` missing, `NULL` nothing, `NaN`, `Inf`: `is.na(x)`, `is.null(x)` to check them, never `==`.
`as.numeric(s)`, `as.integer(x)`, `as.character(x)`, `as.logical(x)`: conversions, `NA` with a warning if they can't.
`?mean` or `help(mean)`: the help, in R on a computer. `ls()`, `rm(x)`: the variables, remove one.
@ Conditions and loops
|if (a > b) {
|  print("bigger")
|} else if (a == b) {
|  print("equal")
|} else {
|  print("smaller")
|}
--
|for (i in 1:3) print(i)
|for (x in c("a", "b")) print(x)
|for (i in seq_along(c("a", "b"))) print(i)
|
|n <- 3
|while (n > 0) n <- n - 1
|repeat {
|  n <- n + 1
|  if (n == 3) break
|}
`break`: leaves the loop. `next`: next round. `seq_along(x)` is safer than `1:length(x)`, which fails if `x` is empty.
`ifelse(x > 0, "yes", "no")`: a choice for every item of a vector.
`switch(s, a = "first", b = "second", "other")`: a choice by name.
@ Functions
|area <- function(w, h = 1) {
|  w * h                    # the last value is returned
|}
|area(3)
|area(h = 2, w = 3)
|
|total <- function(...) sum(...)
|double <- \(x) x * 2       # short form
|
|describe <- function(x) {
|  if (length(x) == 0) return(NULL)
|  list(mean = mean(x), size = length(x))
|}
|describe(c(1, 3))$mean     # 2
The arguments are copied: a function doesn't change the variables outside. `x <<- 5` does it on purpose.
`x |> f(2)`: the same as `f(x, 2)`: `c(4, 9) |> sqrt() |> sum()`.
`stopifnot(x > 0)`, `missing(h)`, `do.call(f, list(1, 2))`: check, was it given, call with a list.
@ Vectors
`c(1, 2, 3)`, `1:5`, `seq(0, 1, by = 0.1)`, `seq(0, 1, length.out = 5)`, `rep(0, 5)`, `numeric(5)`: ways to create them.
`x[1]`: the first, because it counts from 1. `x[-1]`: all but the first. `x[2:3]`, `x[c(1, 3)]`: more items.
`x[x > 2]`: only the ones that pass the test. `x[length(x)]`, `tail(x, 1)`: the last one.
`c(a = 1, b = 2)`, `x["a"]`, `names(x)`: with names.
`x[2] <- 9`, `x <- c(x, 4)`, `append(x, 9, after = 1)`: change, add at the end, insert. `x <- x[-2]`: remove.
`length(x)`, `rev(x)`, `sort(x, decreasing = TRUE)`, `order(x)`, `unique(x)`, `head(x, 3)`: `order` gives the positions that sort.
`x %in% y`, `which(x > 2)`, `match(a, x)`, `any(x > 2)`, `all(x > 2)`: is it there, positions, first position, at least one, all.
`union(x, y)`, `intersect(x, y)`, `setdiff(x, y)`: as sets.
# Numbers and statistics
`sum(x)`, `prod(x)`, `mean(x)`, `median(x)`, `var(x)`, `sd(x)`, `min(x)`, `max(x)`, `range(x)`: with `na.rm = TRUE` they skip `NA`.
`quantile(x)`, `summary(x)`, `table(x)`, `cor(x, y)`, `scale(x)`: quartiles, summary, how many of each, correlation, normalised.
`cumsum(x)`, `diff(x)`, `round(x, 2)`, `floor(x)`, `ceiling(x)`, `sqrt(x)`, `abs(x)`, `exp(x)`, `log(x)`, `log10(x)`, `pi`.
`set.seed(1)`, `sample(1:6, 1)`, `sample(x)`, `runif(5)`, `rnorm(5, mean = 0, sd = 1)`: same numbers every time, dice, shuffle, uniform, normal.
@ Strings
`"abc"` or `'abc'`. `nchar(s)`: length (`length(s)` is `1`). `r"(a\b)"`: backslashes as they are.
`paste("a", 1)`, `paste0("a", 1)`, `paste(x, collapse = ", ")`: joined with a space, without, a whole vector.
`substr(s, 1, 3)`, `strsplit(s, ",")[[1]]`, `toupper(s)`, `tolower(s)`, `trimws(s)`: a piece, pieces, uppercase, lowercase, trim.
`sprintf("%.2f %s %05d", x, s, 7L)`, `format(x, nsmall = 2)`, `format(1e6, big.mark = ",")`: with a format.
`grepl("a", s)`, `sub("a", "b", s)`, `gsub("a", "b", s)`: contains, replace the first, all. They read patterns; `fixed = TRUE` for plain text.
`regmatches(s, gregexpr("[0-9]+", s))[[1]]`: all the matches. `startsWith(s, t)`, `endsWith(s, t)`, `rev(strsplit(s, "")[[1]])`.
@ Lists
|user <- list(name = "Ada", age = 36, langs = c("R", "C"))
|user$name                  # "Ada"
|user[["age"]]              # 36
|user["age"]                # a list with only age
|user$city <- "Rome"        # adds or changes
|user$age <- NULL           # removes
|names(user)
A list can hold values of different types. `length(l)`, `unlist(l)`, `str(l)`: how many, as a vector, what is inside.
# The same function for all
`sapply(x, f)`: a vector. `lapply(x, f)`: a list. `vapply(x, f, numeric(1))`: a vector with a sure type.
`Map(f, x, y)`, `mapply(f, x, y)`: on two together. `Filter(f, x)`, `Reduce(f, x)`: keep some, one value.
`tapply(x, groups, mean)`: for each group. `replicate(3, runif(1))`: repeats.
@ Matrices
`matrix(1:6, nrow = 2)`: filled by column; `byrow = TRUE` by row. `m[1, 2]`, `m[1, ]`, `m[, 2]`: an item, a row, a column.
`dim(m)`, `nrow(m)`, `ncol(m)`, `t(m)`, `rbind(a, b)`, `cbind(a, b)`: sizes, turned, joined by rows, by columns.
`a %*% b`, `solve(a)`, `solve(a, b)`, `det(a)`, `diag(3)`, `eigen(a)`: product, inverse, system, determinant, identity.
`apply(m, 1, sum)`, `apply(m, 2, sum)`: for every row, for every column. `rowSums(m)`, `colMeans(m)`.
@ Data frames
|people <- data.frame(
|  name = c("Ada", "Bo", "Cleo"),
|  age = c(36, 20, 5)
|)
|people$age                              # a column
|people[1, ]                             # a row
|people[people$age > 18, ]               # only some rows
|people[order(-people$age), "name"]      # sorted
|people$adult <- people$age > 18         # new column
|people <- rbind(people, data.frame(name = "Di", age = 40, adult = TRUE))
`head(d)`, `str(d)`, `summary(d)`, `nrow(d)`, `ncol(d)`, `colnames(d)`: to look at it.
`subset(d, age > 18, select = name)`, `with(d, mean(age))`: some rows and columns, use the names directly.
`aggregate(age ~ adult, data = d, FUN = mean)`: a value for every group. `merge(a, b, by = "id")`: joins two tables.
`d$age[is.na(d$age)] <- 0`, `na.omit(d)`: fill or remove the missing values. `d$age <- NULL`: removes a column.
`factor(x, levels = c("low", "high"))`, `levels(f)`, `cut(x, breaks = c(0, 10, 20))`: categories, their names, from numbers.
@ Charts
|x <- 1:10
|plot(x, x^2, type = "b", col = "blue", main = "Squares",
|     xlab = "x", ylab = "y")
|lines(x, x * 5, col = "red", lwd = 2)
|abline(h = 50, lty = 2)
|legend("topleft", legend = c("x²", "5x"), col = c("blue", "red"), lty = 1)
`type`: `"p"` points, `"l"` lines, `"b"` both. `points(x, y)`, `text(x, y, "a")`: add to the chart.
`barplot(table(x))`, `hist(x)`, `boxplot(age ~ group, data = d)`, `pie(x)`, `curve(sin, 0, 6)`: other charts.
`par(mfrow = c(1, 2))`: two side by side. `pch`, `cex`, `xlim`, `ylim`: shape, size, limits.
@ Models and tests
|fit <- lm(mpg ~ wt, data = mtcars)      # a line
|summary(fit)
|coef(fit)
|predict(fit, data.frame(wt = 3))
`y ~ a + b`, `y ~ a * b`, `y ~ .`: with two variables, also their product, with all the others.
`t.test(x, y)`, `chisq.test(t)`, `shapiro.test(x)`, `cor.test(x, y)`: tests; the p-value is in `$p.value`.
`dnorm(x)`, `pnorm(q)`, `qnorm(p)`: density, probability, quantile. The same with `binom`, `pois`, `unif`, `t`.
`optimize(f, c(0, 5))`, `integrate(f, 0, 1)`, `uniroot(f, c(0, 5))`: minimum, integral, where it is zero.
`mtcars`, `iris`, `airquality`: tables ready to try.
@ Files
|write.csv(mtcars, "cars.csv", row.names = FALSE)
|d <- read.csv("cars.csv")
|
|writeLines(c("first", "second"), "a.txt")
|lines <- readLines("a.txt")
|cat("third\n", file = "a.txt", append = TRUE)
`read.csv(p, sep = ";", dec = ",")`: files with the Italian or German settings. `read.table(p, header = TRUE)`: separated by spaces.
`file.exists(p)`, `file.remove(p)`, `list.files()`, `getwd()`, `source("b.R")`: check, delete, list, folder, run another file.
`saveRDS(x, "x.rds")`, `readRDS("x.rds")`: any object. `readline("Name: ")`: asks the user.
@ Dates and errors
`Sys.Date()`, `Sys.time()`, `as.Date("2026-12-25")`, `d + 7`, `as.numeric(d2 - d1)`: today, now, a date, in 7 days, days between.
`format(d, "%d/%m/%Y")`, `weekdays(d)`, `months(d)`, `seq(d, by = "month", length.out = 3)`.
|result <- tryCatch({
|  stop("broken")
|}, error = function(e) {
|  cat("error:", conditionMessage(e), "\n")
|  NA
|}, finally = cat("always\n"))
`stop("message")`, `warning("message")`, `message("text")`: error, warning, note. `try(f(), silent = TRUE)`: goes on.
`object 'x' not found`: the name doesn't exist. `subscript out of bounds`: outside the list or the matrix.
`non-numeric argument to binary operator`: a text in a calculation. `argument is of length zero`: an empty vector in `if`.
`the condition has length > 1`: a vector in `if`: use `any`, `all` or `ifelse`.
`longer object length is not a multiple of shorter object length`: two vectors with different lengths.
@ Classes
|dog <- structure(list(name = "Rex"), class = c("dog", "animal"))
|speak <- function(x, ...) UseMethod("speak")
|speak.animal <- function(x, ...) cat("...\n")
|speak.dog <- function(x, ...) {
|  cat("Woof\n")
|  NextMethod()                          # the one of animal
|}
|speak(dog)
|print.animal <- function(x, ...) cat("<", x$name, ">\n")
|print(dog)
`setClass("Point", representation(x = "numeric"))`, `new("Point", x = 1)`, `p@x`: the more formal way (S4).
`setRefClass(…)`: objects that change in place, with methods. `library(stats)`: loads a package.
% The main operations on containers
%: Operation ¦ Vector ¦ List ¦ Matrix ¦ Data frame
%- Create ¦ c(1, 2, 3) ¦ list(a = 1, b = "x") ¦ matrix(1:6, nrow = 2) ¦ data.frame(a = 1:2, b = 3:4)
%- Size ¦ length(x) ¦ length(l) ¦ dim(m) ¦ nrow(d)¶ncol(d)
%- Read ¦ x[i] ¦ l$a¶l[["a"]] ¦ m[i, j] ¦ d$a¶d[i, "a"]
%- Change ¦ x[i] <- 9 ¦ l$a <- 9 ¦ m[i, j] <- 9 ¦ d$a[i] <- 9
%- Add ¦ c(x, 4) ¦ l$c <- 5 ¦ rbind(m, r)¶cbind(m, k) ¦ d$c <- 5:6¶rbind(d, r)
%- Remove ¦ x[-i] ¦ l$a <- NULL ¦ m[-i, ] ¦ d$a <- NULL¶d[-i, ]
%- Filter ¦ x[x > 2] ¦ Filter(f, l) ¦ m[m[, 1] > 1, ] ¦ d[d$a > 1, ]¶subset(d, a > 1)
%- Contains? ¦ 2 %in% x ¦ "a" %in% names(l) ¦ 2 %in% m ¦ "a" %in% names(d)
%- Sort ¦ sort(x) ¦ l[order(names(l))] ¦ m[order(m[, 1]), ] ¦ d[order(d$a), ]
%- Apply a function ¦ sapply(x, f) ¦ lapply(l, f) ¦ apply(m, 1, f) ¦ sapply(d, f)
"""##

    static let ruby = ##"""
= Ruby | 3.4 · runs in the app
@ Basics
|name = "Ada"
|puts "Hello #{name}"
`# comment`: until the end of the line. `=begin` … `=end`: on more lines.
`puts x`, `print x`, `p x`: write with a new line, without, as in code (useful to look for errors).
`gets.chomp`: reads a line without the new line. `gets.to_i`: as a number.
`x = 5`, `a, b = 1, 2`, `a, b = b, a`: variables have no declared type; two at once; swap.
`MAX = 10`: a constant starts with a capital letter. `$x` global, `@x` of the object, `@@x` of the class.
`+ - * /`, `%`, `**`: `7 / 2` is `3`, `7 / 2.0` is `3.5`, `7.fdiv(2)` is `3.5`. `x += 1`: there is no `x++`.
`== != < <= > >= <=>`, `&&`, `||`, `!`: comparisons and logic. `<=>` gives `-1`, `0` or `1`.
Only `false` and `nil` are false: `0` and `""` are true.
`x ||= 5`: gives a value only if it is `nil` or `false`. `x&.size`: `nil` if `x` is `nil`.
Brackets of a call can be left out. A name with `?` answers true or false, one with `!` changes the object.
`x.class`, `x.is_a?(Integer)`, `x.nil?`, `x.respond_to?(:size)`, `x.methods`: type and checks.
# Convert
`"12abc".to_i`: `12`. `Integer("12")`: raises `ArgumentError` if it isn't a number. `.to_f`, `.to_s`, `.to_a`, `.to_sym`.
@ Conditions and loops
|if a > b
|  puts "bigger"
|elsif a == b
|  puts "equal"
|else
|  puts "smaller"
|end
`puts "ok" if x > 0`, `puts "no" unless x > 0`: on one line. `cond ? x : y`: inside an expression.
|3.times { |i| puts i }            # 0 1 2
|1.upto(3) { |i| puts i }          # 1 2 3
|(1..3).each { |i| puts i }
|1.step(10, 3) { |i| puts i }      # 1 4 7 10
|["a", "b"].each_with_index { |x, i| puts "#{i} #{x}" }
|
|n = 3
|n -= 1 while n > 0
|until n == 3
|  n += 1
|end
`break`: leaves the loop. `next`: next round. `loop do … end`: without end.
|kind = case 7
|       when 0 then "zero"
|       when 1..9 then "small"
|       when Integer then "number"
|       else "other"
|       end
|
|case { name: "Ada", age: 36 }      # by the shape
|in { name: String => who, age: 18.. }
|  puts "#{who} is an adult"
|in [first, *rest]
|  puts first
|end
@ Methods and blocks
|def area(w, h = 1)
|  w * h                            # the last value is returned
|end
|
|def greet(name, title: "Ms.", **others)
|  "#{title} #{name}"
|end
|def sum(*values) = values.sum      # on one line
|
|area 3                             # 3
|greet "Ada", title: "Dr."
`f(*list)`, `f(**hash)`: pass the items as arguments.
|def twice
|  yield 1                          # calls the block
|  yield 2
|end
|twice { |x| puts x }
|
|def each_pair_of(list, &block) = list.each_slice(2, &block)
|
|double = ->(x) { x * 2 }           # lambda
|double.call(4)                     # also double.(4)
|[1, 2].map(&double)
`{ |x| … }` on one line, `do |x| … end` on more lines. `it`: the item, without giving it a name (from 3.4).
`&:upcase`: short for `{ |x| x.upcase }`. `block_given?`: is there a block?
@ Numbers
`x.round(2)`, `x.floor`, `x.ceil`, `x.to_i`, `x.abs`: round, below, above, without decimals, absolute value.
`n.even?`, `n.odd?`, `n.zero?`, `n.positive?`, `n.between?(1, 6)`, `n.clamp(1, 6)`: checks, keeps it inside.
`n.divmod(3)`, `n.gcd(m)`, `n.digits`, `n.to_s(2)`: quotient and remainder, common divisor, digits from the last, in base 2.
`Math.sqrt(x)`, `Math.sin(x)`, `Math::PI`: functions and constants. `rand(1..6)`, `rand`: random.
`1_000_000`, `0xff`, `3.14e2`, `1/3r`: ways to write numbers; `1/3r` is an exact fraction. Integers have no limit.
@ Strings
`"a\n#{x}"`: reads `\n` and values. `'a\n'`: as it is. `s + t`, `s * 3`, `s << t`: joins, repeats, adds to `s`.
`s.length`, `s[0]`, `s[-1]`, `s[1..3]`, `s[1, 3]`: length, characters, from 1 to 3, 3 from the second.
`s.upcase`, `s.downcase`, `s.capitalize`, `s.swapcase`, `s.reverse`: new strings; with `!` they change `s`.
`s.strip`, `s.chomp`, `s.delete("a")`, `s.squeeze`: without spaces at the ends, new line, a letter, doubles.
`s.include?(t)`, `s.start_with?(t)`, `s.end_with?(t)`, `s.empty?`, `s.index(t)`, `s.count("a")`.
`s.sub(t, u)`, `s.gsub(t, u)`: replaces the first one, all of them. `s.tr("a-y", "b-z")`: letter by letter.
`s.split(",")`, `s.chars`, `s.lines`, `s.bytes`: arrays. `list.join(", ")`: the opposite.
`s.center(10)`, `s.ljust(10)`, `s.rjust(5, "0")`: fills. `s.ord`, `97.chr`: code of a character and back.
`format("%05.2f %s %d", x, s, n)` or `"%d%%" % n`: with a format.
|text = <<~END
|  Hello,
|    more lines.
|END
`:name`: a symbol, a fixed name used for keys and methods. `:name.to_s`, `"name".to_sym`.
# Patterns
`s =~ /\d+/`, `s.match?(/\d+/)`: position or `nil`, true or false.
`s.match(/(?<day>\d+)-(\w+)/)`: the match, read with `m[1]` or `m[:day]`. After `=~` also `$1`, `$2`.
`s.scan(/\d+/)`, `s.gsub(/\s+/, " ")`, `s[/\d+/]`: all, replace, the first one.
@ Arrays
`[1, 2, 3]`, `Array.new(3, 0)`, `Array.new(3) { [] }`, `%w[a b c]`, `(1..5).to_a`: ways to create them.
`a[0]`, `a[-1]`, `a.first(2)`, `a.last`, `a[1..]`, `a.dig(0, 1)`: read; `nil` if it isn't there.
`a << x`, `a.push(x)`, `a.pop`, `a.unshift(x)`, `a.shift`: at the end, at the start.
`a.insert(i, x)`, `a.delete(x)`, `a.delete_at(i)`, `a.delete_if { … }`: insert, remove by value, position, test.
`a + b`, `a - b`, `a & b`, `a | b`, `a * ","`: join, remove, in both, without duplicates, join as text.
`a.size`, `a.empty?`, `a.include?(x)`, `a.index(x)`, `a.count(x)`: size, empty, is it there, where, how many.
`a.sort`, `a.reverse`, `a.uniq`, `a.flatten`, `a.compact`, `a.shuffle`, `a.sample`, `a.rotate`: new arrays (`sample` is a random item).
`first, *rest = a`: the first and all the others.
# For arrays and hashes, with a block
`map`, `select`, `reject`, `find`, `partition`: change all, keep, remove, the first, two groups.
`reduce(0) { |sum, x| sum + x }`, `sum`, `min`, `max`, `minmax`, `tally`: one value; `tally` counts the equal ones.
`sort_by { |x| [-x.age, x.name] }`, `min_by`, `max_by`, `group_by`, `each_with_object([])`: by a value.
`any?`, `all?`, `none?`, `each_slice(2)`, `each_cons(2)`, `zip(b)`, `take_while`, `flat_map`: checks, groups, pairs.
|%w[Ada Bo Cleo]
|  .select { |n| n.size > 2 }
|  .map(&:upcase)
|  .sort_by { |n| -n.size }         # ["CLEO", "ADA"]
@ Hashes
|user = { name: "Ada", "age" => 36 }
|user[:name]                        # "Ada"
|user["age"] = 37                   # adds or changes
|user.each { |key, value| puts "#{key}: #{value}" }
`Hash.new(0)`: missing keys give `0`. `Hash.new { |h, k| h[k] = [] }`: missing keys are created.
`h.fetch(k)`, `h.fetch(k, 0)`, `h.dig(:a, :b)`: raises `KeyError`, default, inside other hashes.
`h.key?(k)`, `h.value?(v)`, `h.delete(k)`, `h.size`, `h.keys`, `h.values`: checks, remove, how many, keys, values.
`h.merge(g)`, `h.merge(g) { |k, a, b| a + b }`: joins two. `h.to_a`, `pairs.to_h`: convert.
`h.map`, `h.select`, `h.sort_by { |k, v| -v }`, `h.transform_values { |v| v * 2 }`, `h.sum { |k, v| v }`, `h.invert`.
`{ x:, y: }`: short for `{ x: x, y: y }`. The items keep the order of insertion.
`Set.new([1, 2])`: `add`, `include?`, `|`, `&`, `-`, `subset?`.
@ Classes
|class Animal
|  attr_reader :name                # name can be read
|  attr_accessor :age               # read and changed
|  LEGS = 4
|  @@count = 0
|
|  def initialize(name, age: 0)
|    @name = name
|    @age = age
|    @@count += 1
|  end
|
|  def self.count = @@count         # of the class
|  def speak = "..."
|  def to_s = @name
|  def ==(other) = name == other.name
|
|  private
|
|  def secret = 42
|end
|
|class Dog < Animal
|  def speak = super + "Woof"
|end
|
|d = Dog.new("Rex", age: 3)
|d.age += 1
`private`, `protected`, `public`: from there on. `super`: the method of the parent, with the same arguments.
|module Loud
|  def shout = speak.upcase
|end
|class Cat
|  include Loud, Comparable         # adds their methods
|  attr_reader :age
|  def initialize(age) = @age = age
|  def speak = "meow"
|  def <=>(other) = age <=> other.age    # gives < > == …
|end
|Point = Struct.new(:x, :y)
|Place = Data.define(:name, :city)  # can't be changed
`include Enumerable` with a method `each`: gives `map`, `select`, `sort` and the others.
`define_method`, `send(:name, x)`, `instance_variable_get(:@x)`, `method_missing`: methods made while the program runs.
@ Errors
|begin
|  Integer("x")
|rescue ArgumentError, TypeError => e
|  puts e.message
|else
|  puts "no error"
|ensure
|  puts "always"
|end
`raise "message"`, `raise ArgumentError, "message"`: raises an error. `retry`, in `rescue`: tries again.
`class MyError < StandardError; end`: your own error. In a method `rescue` can be written without `begin`.
`undefined method 'x' for nil`: the object is `nil`. `undefined local variable or method`: a typo.
`ZeroDivisionError`, `TypeError` (`"a" + 1`), `KeyError`, `FrozenError`: division by zero, wrong type, missing key, an object that can't change.
`syntax error, unexpected end-of-input`: an `end` is missing.
@ Files, JSON, time
`File.read(p)`, `File.write(p, s)`, `File.readlines(p, chomp: true)`: everything, write, array of lines.
|File.open("a.txt", "w") do |f|     # closes by itself
|  f.puts "first", "second"
|end
|File.foreach("a.txt") { |line| puts line.chomp }
`"r"` reads, `"w"` writes a new file, `"a"` adds at the end. `ARGV`: the arguments. `exit`: ends.
`File.exist?(p)`, `File.delete(p)`, `File.join(a, b)`, `File.extname(p)`, `Dir.glob("*.rb")`, `Dir.mkdir(p)`, `__dir__`.
`require "json"`: `JSON.parse(s, symbolize_names: true)`, `x.to_json`, `JSON.pretty_generate(x)`.
`require "csv"`, `require "date"`, `require_relative "file"`: a library, a file of yours.
`Time.now`, `t.strftime("%d/%m/%Y %H:%M")`, `t + 60`, `Date.new(2026, 12, 25) + 7`, `Date.parse(s)`, `sleep 0.1`.
% The main operations on containers
%: Operation ¦ String ¦ Array ¦ Hash ¦ Set
%- Create ¦ "abc" ¦ [1, 2] ¦ { a: 1 } ¦ Set[1, 2]
%- How many ¦ s.size ¦ a.size ¦ h.size ¦ t.size
%- Read ¦ s[i] ¦ a[i] ¦ h[k]¶h.fetch(k, x) ¦ 
%- Change ¦ s[i] = "x" ¦ a[i] = x ¦ h[k] = x ¦ 
%- Add ¦ s << "d" ¦ a << x ¦ h[k] = x ¦ t << x
%- Remove by position or key ¦ s.slice!(i) ¦ a.delete_at(i) ¦ h.delete(k) ¦ 
%- Remove by value ¦ s.delete("a") ¦ a.delete(x) ¦ h.reject { |k, v| v == x } ¦ t.delete(x)
%- Contains? ¦ s.include?("a") ¦ a.include?(x) ¦ h.key?(k)¶h.value?(x) ¦ t.include?(x)
%- Find the position ¦ s.index("a") ¦ a.index(x) ¦ h.key(x) ¦ 
%- Join two ¦ s + t ¦ a + b ¦ h.merge(g) ¦ t | u
%- Sort ¦ s.chars.sort.join ¦ a.sort ¦ h.sort.to_h ¦ t.sort
%- Reverse ¦ s.reverse ¦ a.reverse ¦ h.to_a.reverse.to_h ¦ 
"""##

    static let rust = ##"""
= Rust | · 2024 edition · runs over SSH
@ Basics
|fn main() {
|    let name = "Ada";
|    println!("Hello {name}");
|}
`// comment`, `/* comment */`: until the end of the line, on more lines. `/// text` documents what follows.
`let x = 5;`: can't be changed. `let mut x = 5;`: can be. `let x: i64 = 5;`: with the type. `const MAX: u32 = 10;`.
`let x = x + 1;`: a new variable with the same name, also of another type.
The last expression without `;` is the value of a block or of a function.
`println!("{} {}", a, b)`, `print!`, `eprintln!`, `format!(…)`: write, on errors, as a string.
`{x}`, `{:.2}`, `{:5}`, `{:<5}`, `{:05}`, `{:x}`, `{:?}`, `{:#?}`: value, decimals, width, left, zeros, hexadecimal, for tests, on more lines.
`+ - * /`, `%`, `x += 1`: there is no `x++`. `7 / 2` is `3`, `7.0 / 2.0` is `3.5`; the types must be the same.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic. `dbg!(x)`: shows a value and gives it back.
@ Types
`i32`, `u8`, `i64`, `u64`, `usize` (indexes), `f64`, `f32`, `bool`, `char` (`'a'`, 4 bytes), `()` nothing.
`x as f64`, `3.9 as i32` (`3`), `i64::from(x)`, `u8::try_from(x)?`: conversions; the last one checks.
`(1, "a")`: a tuple: `t.0`, or `let (n, s) = t;`. `[1, 2, 3]`, `[0; 5]`: arrays, with a fixed size.
`i32::MAX`, `x.pow(2)`, `x.abs()`, `x.sqrt()`, `x.powi(2)`, `x.powf(0.5)`, `x.round()`, `x.min(y)`, `x.clamp(1, 6)`.
`x.checked_add(y)`, `x.wrapping_add(y)`, `x.saturating_add(y)`: `None`, starts again, stops at the limit.
`1_000_000`, `0xff`, `0b101`, `5u8`, `1e3`: ways to write numbers.
@ Conditions and loops
|let (a, b) = (2, 1);
|if a > b {
|    println!("bigger");
|} else if a == b {
|    println!("equal");
|} else {
|    println!("smaller");
|}
|let kind = if a > 1 { "many" } else { "one" };
|for i in 0..3 { println!("{i}"); }           // 0 1 2
|for i in (1..=10).rev().step_by(3) { println!("{i}"); }
|for (i, x) in ["a", "b"].iter().enumerate() { println!("{i} {x}"); }
|
|let mut n = 3;
|while n > 0 { n -= 1; }
|let result = loop {
|    n += 1;
|    if n == 5 { break n * 2; }                // gives a value
|};
--
|let n = 7;
|let kind = match n {
|    0 => "zero",
|    1 | 2 => "small",
|    3..=9 => "medium",
|    x if x < 0 => "negative",
|    _ => "big",
|};
`break`, `continue`, `break 'outer` with `'outer: for …`: leaves, next round, leaves the outside loop.
@ Functions and closures
|fn area(w: f64, h: f64) -> f64 {
|    w * h
|}
|fn biggest<T: PartialOrd + Copy>(list: &[T]) -> T {
|    let mut max = list[0];
|    for &x in list {
|        if x > max { max = x; }
|    }
|    max
|}
|fn apply(f: impl Fn(i32) -> i32, x: i32) -> i32 { f(x) }
|fn adder(n: i32) -> impl Fn(i32) -> i32 { move |x| x + n }
`|x| x * 2`, `|a, b| { … }`: closures; they see the variables around. `move` takes them.
`Fn`, `FnMut`, `FnOnce`: reads what it sees, changes it, can be called once. `Box<dyn Fn(i32) -> i32>`: to keep different ones.
@ Ownership
Every value has one owner. When the owner ends, the value is freed. Giving it away moves it.
|let a = String::from("hi");
|let b = a;                      // moved: a can't be used
|let c = b.clone();              // a real copy
|let n = 5;
|let m = n;                      // numbers are copied
|
|fn length(s: &String) -> usize { s.len() }    // borrows
|fn add(s: &mut String) { s.push('!'); }       // can change it
|let mut text = c;
|add(&mut text);
|println!("{} {}", length(&text), text);
`&x`: a reference to read, as many as you want. `&mut x`: to change, only one and without others at the same time.
`*r`: the value behind a reference, often automatic.
|fn longest<'a>(a: &'a str, b: &'a str) -> &'a str {
|    if a.len() > b.len() { a } else { b }     // lives as both
|}
`Box<T>`: on the heap, one owner. `Rc<T>`: more owners, `Rc::clone(&x)`. `Arc<T>`: the same between threads.
`RefCell<T>`: `borrow()`, `borrow_mut()`: checks the rules while the program runs. `Weak<T>`: doesn't keep it alive.
@ Strings
`String`: grows, has an owner. `&str`: a view of a text, like `"abc"`. For a parameter use `&str`.
`"a".to_string()`, `String::from("a")`, `&s[0..3]`: from one to the other; the indexes are bytes.
`s.push_str("b")`, `s.push('c')`, `s + "d"`, `format!("{a}{b}")`: add, join.
`s.len()`, `s.is_empty()`, `s.chars().count()`, `s.chars().nth(0)`: bytes, empty, characters, first character. `s[0]` doesn't exist.
`s.contains("a")`, `s.starts_with("a")`, `s.find("a")`, `s.replace("a", "b")`: is it there, starts, `Option` with the position, replace.
`s.trim()`, `s.to_uppercase()`, `s.repeat(3)`, `s.lines()`, `s.split(',')`, `s.split_whitespace()`: the last three give iterators.
`s.split_once('=')`, `s.strip_prefix("a")`: `Option` with the parts. `list.join(", ")`: one string.
`s.parse::<i32>()`: string to number, a `Result`. `n.to_string()`: the opposite. `r"a\b"`: backslashes as they are.
`c.is_numeric()`, `c.is_alphabetic()`, `c.to_digit(10)`, `c as u32`: for a character.
@ Vec, HashMap, HashSet
`let mut v = vec![1, 2, 3];`, `vec![0; 5]`, `Vec::new()`: with values, five zeros, empty.
`v.push(x)`, `v.pop()`, `v.insert(i, x)`, `v.remove(i)`, `v.truncate(2)`, `v.clear()`: `pop` gives an `Option`.
`v[i]`, `v.get(i)`, `v.first()`, `v.last()`: stops outside, or `Option`. `&v[1..3]`: a slice.
`v.len()`, `v.is_empty()`, `v.contains(&x)`, `v.iter().position(|&y| y == x)`: size, empty, is it there, where.
`v.sort()`, `v.sort_by(|a, b| b.cmp(a))`, `v.sort_by_key(|p| p.age)`, `v.reverse()`, `v.dedup()`: in place. Decimals: `v.sort_by(f64::total_cmp)`.
`v.extend(w)`, `v.retain(|x| *x > 1)`, `v.swap(0, 1)`, `v.chunks(2)`, `v.windows(2)`: join, keep some, swap, in groups, neighbours.
|let mut counts: HashMap<char, i32> = HashMap::new();
|for c in "banana".chars() {
|    *counts.entry(c).or_insert(0) += 1;
|}
|for (k, v) in &counts {
|    println!("{k} {v}");
|}
|let total = counts.get(&'a').copied().unwrap_or(0);
`use std::collections::HashMap;`. `m.insert(k, v)`, `m[&k]`, `m.remove(&k)`, `m.contains_key(&k)`, `m.len()`, `m.keys()`, `m.values()`.
`HashMap::from([("a", 1)])`: with values. `BTreeMap`: sorted keys. `HashSet`: `insert`, `contains`, `union`, `intersection`, `difference`.
`VecDeque`: fast at both ends. `BinaryHeap`: `pop` gives the biggest.
@ Iterators
|let v = vec![1, 2, 3, 4];
|let doubled: Vec<i32> = v.iter()
|    .filter(|x| *x % 2 == 0)
|    .map(|x| x * 2)
|    .collect();
|let sum: i32 = v.iter().sum();
|let product = v.iter().fold(1, |acc, x| acc * x);
`iter()` lends the items, `iter_mut()` to change them, `into_iter()` takes them. The work is done only at the end (`collect`, `sum`, `for`).
`enumerate`, `zip`, `rev`, `skip(n)`, `take(n)`, `chain`, `flat_map`, `filter_map`, `take_while`, `cloned`.
`any`, `all`, `find`, `position`, `count`, `max`, `min`, `max_by_key`, `partition`, `last`.
@ Structs, enums, traits
|#[derive(Debug, Clone, PartialEq, Default)]
|struct Point {
|    x: f64,
|    y: f64,
|}
|impl Point {
|    fn new(x: f64, y: f64) -> Self { Self { x, y } }
|    fn length(&self) -> f64 { self.x.hypot(self.y) }
|    fn shift(&mut self, dx: f64) { self.x += dx; }
|}
|struct Meters(f64);                            // without names
`derive`: writes the code for `Debug` (`{:?}`), `Clone`, `Copy`, `PartialEq` (`==`), `Eq`, `Hash`, `PartialOrd`, `Default`. `pub`: seen from outside.
|enum Shape {
|    Circle(f64),
|    Box { w: f64, h: f64 },
|    Empty,
|}
|trait HasArea {
|    fn area(&self) -> f64;
|    fn describe(&self) -> String { format!("area {}", self.area()) }
|}
|impl HasArea for Shape {
|    fn area(&self) -> f64 {
|        match self {
|            Shape::Circle(r) => 3.14 * r * r,
|            Shape::Box { w, h } => w * h,
|            Shape::Empty => 0.0,
|        }
|    }
|}
|fn total(shapes: &[std::boxed::Box<dyn HasArea>]) -> f64 {
|    shapes.iter().map(|s| s.area()).sum()
|}
|impl std::fmt::Display for Shape {              // for {}
|    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
|        write!(f, "shape of {}", self.area())
|    }
|}
`impl<T> Stack<T> { … }`, `where T: Display`: for any type, with a condition. `impl Add for Point`: what `+` does.
`From`, `Into`, `Iterator`, `Drop`, `Deref`: other useful traits.
@ Option and Result
`Some(x)` / `None`: a value that can be missing. `Ok(x)` / `Err(e)`: a result or an error. There is no `null`.
|let list = vec![1, 2];
|if let Some(x) = list.first() { println!("{x}"); }
|let Some(last) = list.last() else { panic!("empty") };
|match "12".parse::<i32>() {
|    Ok(n) => println!("{n}"),
|    Err(e) => println!("error: {e}"),
|}
|fn read(s: &str) -> Result<i32, std::num::ParseIntError> {
|    let n = s.trim().parse::<i32>()?;          // ? passes the error on
|    Ok(n * 2)
|}
`o.unwrap()`, `o.expect("message")`: the value, or stops. `o.unwrap_or(0)`, `o.unwrap_or_default()`: a default.
`o.is_some()`, `r.is_ok()`, `o.map(f)`, `o.and_then(f)`, `o.ok_or("missing")`, `r.ok()`, `r.map_err(f)`: checks and changes.
`Result<(), Box<dyn std::error::Error>>`: any error, also for `main`. `panic!("message")`: stops.
@ Files and input
|use std::fs;
|use std::io::{self, BufRead, Write};
|
|fs::write("a.txt", "one\ntwo\n")?;
|let text = fs::read_to_string("a.txt")?;
|for line in text.lines() { println!("{line}"); }
|
|let mut file = fs::OpenOptions::new().append(true).open("a.txt")?;
|writeln!(file, "three")?;
|
|let mut line = String::new();
|io::stdin().read_line(&mut line)?;             // from the keyboard
|let n: i32 = line.trim().parse()?;
`io::stdin().lines()`: all the lines. `io::stdout().flush()?`: shows at once what `print!` wrote.
`std::env::args().collect::<Vec<_>>()`: the arguments. `std::process::exit(1)`: ends. `Path::new(p).exists()`, `fs::remove_file(p)?`.
@ Threads and async
|use std::sync::{mpsc, Arc, Mutex};
|use std::thread;
|
|let total = Arc::new(Mutex::new(0));
|let threads: Vec<_> = (0..3).map(|i| {
|    let total = Arc::clone(&total);
|    thread::spawn(move || *total.lock().unwrap() += i)
|}).collect();
|for t in threads { t.join().unwrap(); }
|
|let (send, receive) = mpsc::channel();
|thread::spawn(move || send.send("done").unwrap());
|println!("{}", receive.recv()?);
`async fn load() -> String`, `load().await`: need a library such as `tokio`.
`thread::sleep(Duration::from_millis(100))`, `Instant::now().elapsed()`: with `std::time`.
@ Modules, tests, Cargo
`mod shape;`: takes `shape.rs`. `mod shape { pub fn f() {} }`: inside the file. `use shape::f;`, `use crate::shape;`.
|#[cfg(test)]
|mod tests {
|    use super::*;
|
|    #[test]
|    fn adds() {
|        assert_eq!(2 + 2, 4);
|        assert!(3 > 2, "message");
|    }
|}
`cargo new app`, `cargo run`, `cargo test`, `cargo build --release`, `cargo add serde`: new project, run, tests, fast version, add a library.
`cargo fmt`, `cargo clippy`: tidies the code, gives advice. One file alone: `rustc main.rs`, then `./main`.
# Common errors
`borrow of moved value`: it was given away: use `&x` or `.clone()`.
`cannot borrow as mutable`: write `let mut`, or another reference is still in use.
`borrowed value does not live long enough`: the reference lives longer than the value.
`mismatched types`: a conversion is missing, or a `;` too many on the last line.
`the trait bound … is not satisfied`: the type doesn't have that trait: `derive` it or write it.
`non-exhaustive patterns`: a case of the `match` is missing.
% The main operations on containers
%: Operation ¦ Vec ¦ String ¦ HashMap ¦ HashSet
%- Create ¦ vec![1, 2] ¦ String::from("ab") ¦ HashMap::from([("a", 1)]) ¦ HashSet::from([1, 2])
%- Create empty ¦ Vec::new() ¦ String::new() ¦ HashMap::new() ¦ HashSet::new()
%- How many ¦ v.len() ¦ s.chars().count() ¦ m.len() ¦ t.len()
%- Read ¦ v[i]¶v.get(i) ¦ s.chars().nth(i) ¦ m[&k]¶m.get(&k) ¦ 
%- Change ¦ v[i] = x ¦  ¦ m.insert(k, x) ¦ 
%- Add ¦ v.push(x)¶v.insert(i, x) ¦ s.push('c')¶s.push_str("cd") ¦ m.insert(k, x) ¦ t.insert(x)
%- Remove ¦ v.remove(i)¶v.pop() ¦ s.remove(i)¶s.pop() ¦ m.remove(&k) ¦ t.remove(&x)
%- Contains? ¦ v.contains(&x) ¦ s.contains("a") ¦ m.contains_key(&k) ¦ t.contains(&x)
%- Join two ¦ v.extend(w) ¦ s + &t ¦ m.extend(n) ¦ &t | &u
%- Sort ¦ v.sort() ¦  ¦ BTreeMap ¦ BTreeSet
%- Walk ¦ for x in &v ¦ for c in s.chars() ¦ for (k, x) in &m ¦ for x in &t
"""##

    static let sql = ##"""
= SQL | · SQLite 3 · runs in the app
@ Basics
Every command ends with `;`. Uppercase and lowercase are the same in the commands; it is usual to write them uppercase.
`-- comment`, `/* comment */`: until the end of the line, on more lines.
`'text'`: strings use single quotes; `''` inside is an apostrophe. `"name"`: double quotes are for names of tables and columns.
A `.sql` file starts from an empty database every time: first create the tables, then use them.
@ Tables
|CREATE TABLE author (
|  id INTEGER PRIMARY KEY,          -- filled by itself
|  name TEXT NOT NULL
|);
|CREATE TABLE book (
|  id INTEGER PRIMARY KEY,
|  title TEXT NOT NULL,
|  author_id INTEGER REFERENCES author(id) ON DELETE CASCADE,
|  price REAL DEFAULT 0 CHECK (price >= 0),
|  code TEXT UNIQUE
|);
`INTEGER`, `REAL`, `TEXT`, `BLOB`: integer, decimal, text, bytes. There is no type for dates: they are text such as `'2026-12-25'`.
`CREATE TABLE IF NOT EXISTS t (…)`: no error if it is already there.
`PRIMARY KEY (a, b)`: a key made of two columns. `STRICT` after the last bracket: checks the types.
`ALTER TABLE t ADD COLUMN c TEXT`, `RENAME TO u`, `RENAME COLUMN a TO b`, `DROP COLUMN c`: change a table.
`DROP TABLE IF EXISTS t`: deletes the table and its data.
`PRAGMA foreign_keys = ON`: SQLite checks `REFERENCES` only after this.
`CREATE INDEX i ON book(title)`: makes the searches on that column faster.
@ Add, change, delete
|INSERT INTO author (name) VALUES ('Ada'), ('Bo');
|UPDATE book SET price = price * 0.9 WHERE author_id = 1;
|DELETE FROM book WHERE price = 0;
Without `WHERE`, `UPDATE` and `DELETE` change all the rows.
`INSERT INTO t SELECT … FROM u`: adds the result of a query.
`INSERT … ON CONFLICT(code) DO UPDATE SET price = excluded.price`: changes the row if it is already there. `INSERT OR IGNORE`: skips it.
`RETURNING *`: shows the rows that were changed.
@ Read
|SELECT title, price * 1.1 AS with_tax
|FROM book
|WHERE price > 10
|ORDER BY price DESC, title
|LIMIT 5 OFFSET 10;
`SELECT *`: all the columns. `SELECT DISTINCT c`: without duplicates.
`AS`: gives a name to a column or a table. `ORDER BY c ASC | DESC`: from the smallest, from the biggest.
`LIMIT n OFFSET k`: `n` rows after the first `k`.
Order of work: `FROM`, `JOIN`, `WHERE`, `GROUP BY`, `HAVING`, `SELECT`, `ORDER BY`, `LIMIT`.
# Conditions
`=`, `<>` or `!=`, `<`, `<=`, `>`, `>=`, `AND`, `OR`, `NOT`: comparisons.
`price BETWEEN 5 AND 10`: both included. `name IN ('Ada', 'Bo')`: one of these.
`name LIKE 'A%'`: starts with A; `%` is any text, `_` one character. `GLOB 'A*'`: the same, but looks at the case.
`email IS NULL`, `IS NOT NULL`: missing or not. `= NULL` is never true.
`EXISTS (SELECT …)`: true if the query finds something.
@ Groups
|SELECT author_id, COUNT(*) AS books, AVG(price) AS average
|FROM book
|GROUP BY author_id
|HAVING COUNT(*) > 1;
`COUNT(*)`: rows. `COUNT(c)`: rows where `c` isn't `NULL`. `COUNT(DISTINCT c)`: different values.
`SUM(c)`, `AVG(c)`, `MIN(c)`, `MAX(c)`: sum, average, smallest, biggest. They skip `NULL`.
`GROUP_CONCAT(c, ', ')`: the values in one string.
`WHERE` chooses the rows before the groups are made, `HAVING` chooses the groups.
@ More tables together
|SELECT b.title, a.name
|FROM book AS b
|JOIN author AS a ON a.id = b.author_id;
|
|SELECT a.name, COUNT(b.id) AS books      -- also who has none
|FROM author AS a
|LEFT JOIN book AS b ON b.author_id = a.id
|GROUP BY a.id;
`JOIN` (or `INNER JOIN`): only the rows with a pair. `LEFT JOIN`: all the rows on the left, with `NULL` if there is no pair.
`RIGHT JOIN`, `FULL JOIN`: all the ones on the right, all of both. `CROSS JOIN`: every row with every row.
`USING (id)`: when the column has the same name in both.
`UNION`: the rows of two queries without duplicates. `UNION ALL`: all of them. `INTERSECT`: in both. `EXCEPT`: only in the first.
@ Queries inside queries
`WHERE price > (SELECT AVG(price) FROM book)`: compares with one value.
`WHERE id IN (SELECT author_id FROM book)`: compares with a list.
|WITH expensive AS (
|  SELECT * FROM book WHERE price > 20
|)
|SELECT COUNT(*) FROM expensive;
--
|WITH RECURSIVE n(i) AS (       -- numbers from 1 to 5
|  SELECT 1
|  UNION ALL
|  SELECT i + 1 FROM n WHERE i < 5
|)
|SELECT i FROM n;
`CREATE VIEW cheap AS SELECT …`: a query with a name, used like a table.
@ Window functions
|SELECT title, price,
|  RANK() OVER (ORDER BY price DESC) AS position,
|  SUM(price) OVER (PARTITION BY author_id) AS of_author,
|  SUM(price) OVER (ORDER BY id) AS so_far
|FROM book;
They work on more rows without joining them into one. `PARTITION BY` divides the rows, `ORDER BY` gives the order.
`ROW_NUMBER()`, `RANK()`, `DENSE_RANK()`: 1 2 3 4, 1 2 2 4, 1 2 2 3 when two are equal.
`LAG(c)`, `LEAD(c)`: the value of the row before, of the row after.
@ Functions
`a || b`: joins strings. `LENGTH(s)`, `UPPER(s)`, `LOWER(s)`, `TRIM(s)`: length, uppercase, lowercase, without spaces at the ends.
`SUBSTR(s, 1, 3)`: the first 3 characters (it counts from 1). `REPLACE(s, 'a', 'b')`, `INSTR(s, 'a')`: replaces, finds the position (`0` if missing).
`ROUND(x, 2)`, `ABS(x)`, `RANDOM()`: rounds, absolute value, random integer.
`5 / 2` is `2`: with integers the decimals are cut. `5 / 2.0` is `2.5`. `%`: remainder.
`CAST(s AS INTEGER)`: changes the type. `TYPEOF(x)`: the type of a value.
`COALESCE(a, b, 0)`: the first that isn't `NULL`. `NULLIF(a, 0)`: `NULL` if `a` is `0`. `IIF(cond, a, b)`: one or the other.
`printf('%.2f', x)`: text with 2 decimals.
|SELECT title,
|  CASE
|    WHEN price < 10 THEN 'cheap'
|    WHEN price < 30 THEN 'normal'
|    ELSE 'expensive'
|  END AS kind
|FROM book;
# Dates
`DATE('now')`, `DATETIME('now', 'localtime')`: today, date and time of here.
`DATE('2026-12-25', '+7 days')`, `'start of month'`, `'-1 year'`: moves a date.
`STRFTIME('%Y', d)`: a part of the date, as text (`%m` month, `%d` day, `%H` hour, `%w` day of the week from Sunday `0`).
`JULIANDAY(a) - JULIANDAY(b)`: days between two dates.
# JSON
`json_extract(c, '$.name')` or `c ->> '$.name'`: a value inside a JSON text. `json_each(c)`: one row for each item.
@ Transactions
|BEGIN;
|UPDATE account SET money = money - 10 WHERE id = 1;
|UPDATE account SET money = money + 10 WHERE id = 2;
|COMMIT;                        -- or ROLLBACK to undo
Between `BEGIN` and `COMMIT` the changes happen all together or not at all.
# Triggers
|CREATE TRIGGER log_price AFTER UPDATE OF price ON book
|BEGIN
|  INSERT INTO log VALUES (OLD.price, NEW.price);
|END;
@ Common errors
`no such table`, `no such column`: a typo, or a text in double quotes instead of single ones.
`UNIQUE constraint failed`, `NOT NULL constraint failed`: a value that is already there, a value that is missing.
`FOREIGN KEY constraint failed`: the row it refers to doesn't exist.
`near "x": syntax error`: something is wrong right before that word, often a comma or a `;`.
`ambiguous column name`: two tables have that column: write `book.id`.
% The same thing in other databases
%: What ¦ SQLite ¦ PostgreSQL ¦ MySQL
%- Number by itself ¦ INTEGER PRIMARY KEY ¦ GENERATED ALWAYS AS IDENTITY ¦ AUTO_INCREMENT
%- Now ¦ DATETIME('now') ¦ NOW() ¦ NOW()
%- Join strings ¦ a || b ¦ a || b ¦ CONCAT(a, b)
%- One string for a group ¦ GROUP_CONCAT(c) ¦ STRING_AGG(c, ',') ¦ GROUP_CONCAT(c)
%- Add or change ¦ ON CONFLICT … DO UPDATE ¦ ON CONFLICT … DO UPDATE ¦ ON DUPLICATE KEY UPDATE
%- Year of a date ¦ STRFTIME('%Y', d) ¦ EXTRACT(YEAR FROM d) ¦ YEAR(d)
%- Search in any case ¦ LIKE ¦ ILIKE ¦ LIKE
%- First rows ¦ LIMIT 5 ¦ LIMIT 5 ¦ LIMIT 5
"""##

    static let swift = ##"""
= Swift | 6 · runs over SSH
@ Basics
|let name = "Ada"
|print("Hello \(name)")
`// comment`, `/* comment */`: until the end of the line, on more lines. No `;` is needed. `/// text` documents what follows.
`let x = 5`: can't be changed. `var x = 5`: can be. `let x: Double = 5`: with the type.
`import Foundation`: dates, files, formats, JSON.
`print(a, b, separator: ", ", terminator: "")`: writes. `readLine()`: a line, or `nil` at the end.
`"\(name) is \(age + 1)"`: values inside a string.
`+ - * /`, `%`, `x += 1`: there is no `x++`. `7 / 2` is `3`, `7.0 / 2` is `3.5`; the types must be the same.
`== != < <= > >=`, `&&`, `||`, `!`: comparisons and logic. `===`: the same object.
`(name: "Ada", age: 36)`: a tuple: `p.name`, or `let (n, a) = p`. `typealias ID = Int`: another name.
@ Types and optionals
`Int`, `Double`, `Float`, `Bool`, `String`, `Character`, `UInt8`, `Int64`, `Any`, `Void`.
`Double(n)`, `Int(3.9)` (`3`), `String(n)`: conversions, always written. `Int("12")`: optional, `nil` if it can't.
`Int.max`, `1_000_000`, `0xff`, `0b101`: limit, ways to write numbers. `x &+ y`: goes over the limit without stopping.
`x.rounded()`, `x.squareRoot()`, `abs(x)`, `min(a, b)`, `max(a, b)`, `pow(x, 2)`, `Double.pi`: numbers.
`Int.random(in: 1...6)`, `Double.random(in: 0..<1)`, `Bool.random()`: random.
# Optionals
`var s: String?`: a value or `nil`. `s ?? "none"`: a default. `s?.count`: `nil` if `s` is `nil`. `s!`: stops if it is `nil`.
|let text: String? = "12"
|if let text {                       // only if there is one
|    print(text.count)
|}
|func half(_ s: String?) -> Int? {
|    guard let s, let n = Int(s) else { return nil }
|    return n / 2                    // s and n can be used here
|}
`x as? Dog`, `x as! Dog`, `x is Dog`: tries, forces, checks the type.
@ Conditions and loops
|let a = 2
|if a > 1 {
|    print("bigger")
|} else if a == 1 {
|    print("equal")
|} else {
|    print("smaller")
|}
|let kind = if a > 1 { "many" } else { "one" }    // a value
|
|for i in 0..<3 { print(i) }                      // 0 1 2
|for i in 1...3 { print(i) }                      // 1 2 3
|for i in stride(from: 10, to: 0, by: -3) { print(i) }
|for x in ["a", "b"] where x != "a" { print(x) }
|for (i, x) in ["a", "b"].enumerated() { print(i, x) }
|
|var n = 3
|while n > 0 { n -= 1 }
|repeat { n += 1 } while n < 3
`cond ? x : y`: a condition inside an expression. `break`, `continue`, `break outer` with `outer: for …`.
|let point = (2, 0)
|switch point {
|case (0, 0): print("origin")
|case (let x, 0): print("on the x axis at \(x)")
|case let (x, y) where x == y: print("diagonal")
|default: print("elsewhere")
|}
|let size = switch n {
|case ..<0: "negative"
|case 0, 1: "small"
|case 2...9: "medium"
|default: "big"
|}
`switch` must cover every case and doesn't go on to the next one; `fallthrough` does it on purpose.
@ Functions and closures
|func area(width: Double, height: Double = 1) -> Double {
|    width * height                  // one line: no return
|}
|area(width: 3)
|
|func move(_ x: Int, by amount: Int) -> Int { x + amount }
|move(5, by: 2)                      // names outside and inside
|
|func sum(_ values: Int...) -> Int { values.reduce(0, +) }
|func swapThem(_ a: inout Int, _ b: inout Int) { (a, b) = (b, a) }
|var p = 1, q = 2
|swapThem(&p, &q)
--
|let double = { (x: Int) -> Int in x * 2 }
|let add: (Int, Int) -> Int = { $0 + $1 }
|func apply(_ x: Int, _ f: (Int) -> Int) -> Int { f(x) }
|apply(5) { $0 * 3 }                 // the closure goes outside
`@escaping`: the closure is kept for later. `[weak self] in`: doesn't keep the object alive. `defer { … }`: at the end of the block.
|func biggest<T: Comparable>(_ list: [T]) -> T? {
|    var best = list.first
|    for x in list where x > best! { best = x }
|    return best
|}
@ Strings
`s.count`, `s.isEmpty`, `s.first`, `s.last`: length, empty, first and last character (optional).
`s.uppercased()`, `s.lowercased()`, `s.capitalized`, `String(s.reversed())`: changes.
`s.contains("a")`, `s.hasPrefix("a")`, `s.hasSuffix("a")`: is it there, starts, ends.
`s + t`, `s += "a"`, `s.append("a")`, `String(repeating: "-", count: 5)`: join, add, repeat.
`s.split(separator: ",")`, `s.components(separatedBy: ", ")`, `list.joined(separator: ", ")`: pieces, joined.
`s.prefix(3)`, `s.suffix(3)`, `s.dropFirst()`, `s.dropLast(2)`: pieces; `String(…)` makes a string from them.
`s.replacingOccurrences(of: "a", with: "b")`, `s.trimmingCharacters(in: .whitespacesAndNewlines)`: with Foundation.
`Array(s)[2]`: the third character; `s[2]` doesn't exist. `s[s.index(s.startIndex, offsetBy: 2)]`: the same.
`String(format: "%.2f %05d", x, n)`, `c.isNumber`, `c.isLetter`, `c.asciiValue`: with a format; for a character.
|let long = """
|    More lines,
|      with their spaces
|    """
`s.matches(of: /\d+/)`, `s.firstMatch(of: /(\d+)-(\w+)/)`, `s.replacing(/\s+/, with: " ")`: patterns; the groups are `m.1`, `m.2`.
@ Arrays, dictionaries, sets
`[1, 2, 3]`, `[Int]()`, `Array(repeating: 0, count: 5)`, `Array(1...5)`: ways to create them.
`a[0]`, `a.first`, `a.last`, `a[1...]`, `a.count`, `a.isEmpty`: outside the program stops; `first` and `last` are optional.
`a.append(x)`, `a += [x, y]`, `a.insert(x, at: 0)`, `a[0] = x`: add, more than one, at a position, change.
`a.remove(at: i)`, `a.removeLast()`, `a.removeAll { $0 < 0 }`: remove.
`a.contains(x)`, `a.firstIndex(of: x)`, `a.contains { $0 > 2 }`: is it there, where (optional), by a test.
`a.sort()`, `a.sorted(by: >)`, `a.reversed()`, `a.shuffled()`, `a.randomElement()`, `a.swapAt(0, 1)`.
Arrays, dictionaries and strings are copied when they are assigned.
|struct Person { let name: String; let age: Int }
|let people = [Person(name: "Ada", age: 36), Person(name: "Bo", age: 20)]
|
|let names = people.filter { $0.age > 30 }.map(\.name)
|let byAge = people.sorted { $0.age < $1.age }
|let total = people.reduce(0) { $0 + $1.age }
|let groups = Dictionary(grouping: people) { $0.age > 30 }
|let oldest = people.max { $0.age < $1.age }
`compactMap { Int($0) }`, `flatMap`, `forEach`, `allSatisfy`, `zip(a, b)`, `prefix(while:)`: without `nil`, one list from many, for each, all, pairs.
|var ages = ["Ada": 36, "Bo": 20]
|ages["Cleo"] = 5                    // adds or changes
|ages["Bo"] = nil                    // removes
|ages["Zed", default: 0] += 1        // counts
|for (name, age) in ages.sorted(by: { $0.key < $1.key }) {
|    print(name, age)
|}
`d[k]`: optional. `d.keys`, `d.values`, `d.count`, `d.removeValue(forKey: k)`, `d.mapValues { $0 * 2 }`.
`Set([1, 2])`: `insert`, `contains`, `remove`, `union`, `intersection`, `subtracting`, `isSubset(of:)`.
@ Structs and classes
|struct Point {                      // copied
|    var x = 0.0, y = 0.0
|    static let origin = Point()
|
|    var length: Double { (x * x + y * y).squareRoot() }
|    mutating func shift(by dx: Double) { x += dx }
|    static func + (a: Point, b: Point) -> Point {
|        Point(x: a.x + b.x, y: a.y + b.y)
|    }
|}
--
|class Animal {                      // shared
|    let name: String
|    private(set) var age = 0 {
|        didSet { print("age is now \(age)") }
|    }
|    init(name: String) { self.name = name }
|    deinit { print("freed") }
|    func grow() { age += 1 }
|    func speak() -> String { "..." }
|}
|final class Dog: Animal {
|    let breed: String
|    init(name: String, breed: String) {
|        self.breed = breed          // first its own values
|        super.init(name: name)
|    }
|    override func speak() -> String { super.speak() + "Woof" }
|}
`private`, `fileprivate`, `internal` (the default), `public`: only here, in the file, in the module, everybody.
`lazy var`: calculated the first time. `weak var`: doesn't keep the object alive. `convenience init`, `required init`, `init?`: may give `nil`.
`subscript(i: Int) -> T { … }`: what `x[i]` does. `extension String { … }`: adds methods to a type.
@ Enums and protocols
|enum Shape {
|    case circle(radius: Double)
|    case box(Double, Double)
|    case none
|
|    var area: Double {
|        switch self {
|        case .circle(let r): 3.14 * r * r
|        case let .box(w, h): w * h
|        case .none: 0
|        }
|    }
|}
|enum Color: String, CaseIterable { case red, blue }
|Color(rawValue: "red")              // optional
|Color.allCases.count                // 2
|if case .box(let w, _) = Shape.box(2, 3) { print(w) }
--
|protocol Named {
|    var name: String { get }
|    func hello() -> String
|}
|extension Named {
|    func hello() -> String { "I am \(name)" }    // default
|}
|struct User: Named, Codable, Hashable, Comparable {
|    var name: String
|    static func < (a: User, b: User) -> Bool { a.name < b.name }
|}
|let anyone: [any Named] = [User(name: "Ada")]
|func show(_ x: some Named) { print(x.hello()) }
`Equatable` (`==`), `Hashable` (keys), `Comparable` (`<`), `Identifiable` (`id`), `Codable` (JSON), `CustomStringConvertible` (`description`), `Sendable`.
`some P`: one type that isn't named. `any P`: different types together. `associatedtype Item`: a type to be chosen.
@ Errors
|enum LoadError: Error { case missing, broken(code: Int) }
|
|func load(_ n: Int) throws -> String {
|    if n == 0 { throw LoadError.missing }
|    if n < 0 { throw LoadError.broken(code: n) }
|    return "ok"
|}
|do {
|    print(try load(1))
|    _ = try load(-5)
|} catch LoadError.missing {
|    print("missing")
|} catch {
|    print("error:", error)
|}
|let maybe = try? load(0)            // nil
`try!`: stops if there is an error. `Result<T, Error>`: `.success(x)`, `.failure(e)`, `try r.get()`.
`fatalError("message")`, `precondition(x > 0)`, `assert(x > 0)`: stop the program; the last one only in tests.
`Unexpectedly found nil`: a `!` on a missing value. `Index out of range`: outside the array.
`Value of optional type must be unwrapped`: use `if let`, `guard let` or `??`. `Cannot find 'x' in scope`: a typo.
@ async and await
|func load(_ n: Int) async throws -> Int {
|    try await Task.sleep(for: .milliseconds(10))
|    return n * 2
|}
|async let a = load(1)
|async let b = load(2)               // together
|print(try await a + b)
|
|let all = try await withThrowingTaskGroup(of: Int.self) { group in
|    for i in 1...3 { group.addTask { try await load(i) } }
|    var total = 0
|    for try await x in group { total += x }
|    return total
|}
|actor Counter {                     // one at a time
|    var value = 0
|    func add() { value += 1 }
|}
|let c = Counter()
|await c.add()
`Task { await f() }`: starts it from normal code. `@MainActor`: on the main thread, for the interface. `for await x in stream`.
@ Files, JSON, dates
|import Foundation
|
|let url = URL(fileURLWithPath: "a.txt")
|try "first\nsecond\n".write(to: url, atomically: true, encoding: .utf8)
|let text = try String(contentsOf: url, encoding: .utf8)
|for line in text.split(separator: "\n") { print(line) }
|
|struct User: Codable { var name: String; var age: Int? }
|let data = try JSONEncoder().encode(User(name: "Ada"))
|let user = try JSONDecoder().decode(User.self, from: data)
`FileManager.default.fileExists(atPath: p)`, `.removeItem(at: url)`, `.contentsOfDirectory(atPath: p)`: files and folders.
`Date()`, `Date().addingTimeInterval(3600)`, `Calendar.current.date(byAdding: .day, value: 7, to: d)`: now, in an hour, in 7 days.
`d.formatted(date: .numeric, time: .shortened)`, `DateFormatter()` with `dateFormat = "dd/MM/yyyy"`: to text.
`CommandLine.arguments`, `exit(1)`: arguments, ends. `swift a.swift`, `swiftc a.swift -o a`: run, compile.
@ SwiftUI in short
|struct CounterView: View {
|    @State private var count = 0
|
|    var body: some View {
|        VStack(spacing: 12) {
|            Text("Count: \(count)").font(.title)
|            Button("Add") { count += 1 }
|        }
|        .padding()
|    }
|}
`@State`: a value of the view. `@Binding`: one of the parent, passed with `$count`. `@Observable class`: data shared by views.
`HStack`, `VStack`, `ZStack`, `List`, `ForEach(items) { … }`, `NavigationStack`, `TextField("Name", text: $name)`, `Toggle`, `Image(systemName: "star")`.
`.task { await load() }`, `.onAppear { }`, `.onChange(of: x) { }`, `.sheet(isPresented: $show) { }`: when something happens.
% The main operations on containers
%: Operation ¦ Array ¦ Dictionary ¦ Set ¦ String
%- Create ¦ [1, 2] ¦ ["a": 1] ¦ Set([1, 2]) ¦ "abc"
%- Create empty ¦ [Int]() ¦ [String: Int]() ¦ Set<Int>() ¦ ""
%- How many ¦ a.count ¦ d.count ¦ s.count ¦ t.count
%- Read ¦ a[i]¶a.first ¦ d[k]¶d[k, default: 0] ¦  ¦ Array(t)[i]
%- Change ¦ a[i] = x ¦ d[k] = x ¦  ¦ 
%- Add ¦ a.append(x)¶a.insert(x, at: i) ¦ d[k] = x ¦ s.insert(x) ¦ t.append("d")
%- Remove ¦ a.remove(at: i)¶a.removeLast() ¦ d[k] = nil ¦ s.remove(x) ¦ t.removeLast()
%- Contains? ¦ a.contains(x) ¦ d[k] != nil ¦ s.contains(x) ¦ t.contains("a")
%- Join two ¦ a + b ¦ d.merging(e) { $1 } ¦ s.union(r) ¦ t + u
%- Sort ¦ a.sorted() ¦ d.sorted { $0.key < $1.key } ¦ s.sorted() ¦ String(t.sorted())
%- Reverse ¦ Array(a.reversed()) ¦  ¦  ¦ String(t.reversed())
%- Walk ¦ for x in a ¦ for (k, v) in d ¦ for x in s ¦ for c in t
"""##

    static let typescript = ##"""
= TypeScript | 6.0 · runs in the app
@ Basic types
TypeScript is JavaScript with types: everything in the JavaScript sheet also works here.
`let n: number = 5`: the type goes after the name. If there is a value the type can be left out: `let n = 5`.
`string`, `number`, `boolean`, `bigint`: the simple types. `null` and `undefined` are types too.
`number[]` or `Array<number>`: array. `readonly number[]`: an array that can't be changed.
`[string, number]`: tuple, with a type for each position. `[x: number, y?: number]`: with names, the second optional.
`any`: turns the checks off, avoid it. `unknown`: any value, to be checked before it is used.
`void`: a function that returns nothing. `never`: a value that can't exist (a function that always throws).
`object`, `Record<string, number>`: any object, an object with string keys and number values.
|const scores: Record<string, number> = { ada: 10 };
|const pair: [string, number] = ["ada", 10];
|const names: readonly string[] = ["ada", "bo"];
|let id: string | number = 7;
|id = "A7";
@ Functions
|function area(width: number, height = 1): number {
|  return width * height;
|}
|const greet = (name: string, title?: string): string =>
|  title ? ˋ${title} ${name}ˋ : name;
|
|function sum(...values: number[]): number {
|  return values.reduce((a, b) => a + b, 0);
|}
|type Compare = (a: number, b: number) => number;
|const byValue: Compare = (a, b) => a - b;
`title?: string`: an optional parameter; inside it is `string | undefined`.
|function parse(x: string): number;
|function parse(x: number): string;
|function parse(x: string | number) {     // the code for both
|  return typeof x === "string" ? Number(x) : String(x);
|}
@ Interfaces and type names
|interface User {
|  readonly id: number;         // can't be changed later
|  name: string;
|  email?: string;              // optional
|  greet(): string;
|}
|interface Admin extends User {
|  level: number;
|}
|type Point = { x: number; y: number };
|type Point3 = Point & { z: number };     // both together
|type Dictionary = { [key: string]: number };
What counts is the shape: an object with the right properties is accepted, whatever its class.
`interface`: for objects, can be extended. `type`: a name for any type, also unions and tuples.
@ Unions and checks
`type Size = "small" | "large"`: only these values. `string | null`: a string or nothing.
|function show(x: string | number | Date) {
|  if (typeof x === "string") return x.toUpperCase();
|  if (x instanceof Date) return x.toISOString();
|  return x.toFixed(2);         // here x is a number
|}
`"name" in x`: the check for a property. `x == null`: `null` or `undefined`.
|type Shape =
|  | { kind: "circle"; radius: number }
|  | { kind: "square"; side: number };
|
|function size(s: Shape): number {
|  switch (s.kind) {
|    case "circle": return Math.PI * s.radius ** 2;
|    case "square": return s.side ** 2;
|    default: {
|      const missing: never = s;  // error if a case is forgotten
|      return missing;
|    }
|  }
|}
--
|function isText(x: unknown): x is string {
|  return typeof x === "string";
|}
|const texts = ["a", 1, "b"].filter(isText);   // string[]
@ Say more about a value
`x as string`: “trust me, it is a string”. There is no check when the program runs.
`x!`: “it isn't `null` or `undefined`”.
`["a", "b"] as const`: the exact values, read-only.
`value satisfies Type`: checks the type but keeps the exact one.
|const sizes = ["S", "M", "L"] as const;
|type Size = (typeof sizes)[number];           // "S" | "M" | "L"
|
|const colors = {
|  red: "#f00",
|  blue: [0, 0, 255],
|} satisfies Record<string, string | number[]>;
|colors.red.toUpperCase();                     // still a string
@ Generics
|function first<T>(items: T[]): T | undefined {
|  return items[0];
|}
|first([1, 2]);                 // number | undefined
|
|function get<T, K extends keyof T>(obj: T, key: K): T[K] {
|  return obj[key];
|}
|class Box<T> {
|  constructor(public value: T) {}
|}
|interface Page<T = string> { items: T[]; next?: number }
`T extends { length: number }`: only the types with that property.
`<const T>`: keeps the exact values that are passed.
@ Classes
|abstract class Animal {
|  private secret = 42;         // only in this class
|  protected legs = 4;          // also in the ones that extend it
|  static count = 0;
|
|  constructor(public readonly name: string) {  // creates this.name
|    Animal.count++;
|  }
|  abstract speak(): string;
|}
|
|class Dog extends Animal {
|  override speak() { return ˋ${this.name}: woof, ${this.legs} legsˋ; }
|}
`class A implements B, C`: must have everything that the interfaces ask for.
`#name`: private also when the program runs; `private` is checked only by TypeScript.
@ Enums
|enum Level { Low = 1, Medium, High }
|enum Color { Red = "RED", Blue = "BLUE" }
|
|Level.High;                    // 3
|Level[3];                      // "High"
Often a union is simpler: `type Color = "red" | "blue"`.
@ Types from other types
`keyof T`: the names of the properties. `T["name"]`: the type of a property. `typeof x`: the type of a value.
`Partial<T>`, `Required<T>`, `Readonly<T>`: all optional, all required, all read-only.
`Pick<T, "a" | "b">`, `Omit<T, "a">`: only some properties, all but some.
`Record<K, V>`: an object with keys `K` and values `V`.
`Exclude<U, "a">`, `Extract<U, string>`, `NonNullable<T>`: remove or keep the parts of a union.
`ReturnType<typeof f>`, `Parameters<typeof f>`: result and parameters of a function.
`Awaited<Promise<T>>`: the value of a promise.
|interface User { id: number; name: string; email?: string }
|type NewUser = Omit<User, "id">;
|type Flags = { [K in keyof User]: boolean };       // from every key
|type Getters = {
|  [K in keyof User as ˋget${Capitalize<K>}ˋ]: () => User[K];
|};
|type Item<T> = T extends (infer U)[] ? U : T;      // condition
@ Promises, errors and JSON
|async function load(id: number): Promise<{ name: string }> {
|  if (id < 0) throw new RangeError("id");
|  return { name: "Ada" };
|}
|try {
|  const user = await load(1);
|  console.log(user.name);
|} catch (e) {                  // e is unknown
|  if (e instanceof Error) console.log(e.message);
|}
`JSON.parse(s) as User`: `JSON.parse` returns `any`, and nobody checks that the shape is right.
@ Modules
`export interface User {}`, `import type { User } from "./user"`: types are taken with `import type` and disappear from the JavaScript.
`import { f, type User } from "./user"`: values and types together.
`declare const VERSION: string`: exists at run time, TypeScript only needs to know its type.
`file.d.ts`: only types, for a library written in JavaScript.
@ tsconfig.json and tsc
|{
|  "compilerOptions": {
|    "strict": true,
|    "target": "es2022",
|    "noUncheckedIndexedAccess": true
|  }
|}
`strict`: all the main checks, always worth it. `noUncheckedIndexedAccess`: `a[i]` can be `undefined`.
`tsc file.ts`: writes the JavaScript. `tsc --noEmit`: only checks.
`// @ts-expect-error`: an error is expected on the next line. `// @ts-ignore`: hides it.
# Common errors
`Type 'x' is not assignable to type 'y'`: the value has another type.
`Property 'x' does not exist on type 'y'`: a typo, or the union has to be checked first.
`Object is possibly 'undefined'`: check it with `if`, `?.` or `??`.
`Parameter 'x' implicitly has an 'any' type`: write the type of the parameter.
% How to write a type
%: What ¦ Type ¦ Example
%- One of these values ¦ "a" | "b" ¦ let x: "a" | "b" = "a"
%- Maybe missing ¦ T | undefined ¦ let x: string | undefined
%- List ¦ T[] ¦ let x: number[] = [1, 2]
%- Fixed positions ¦ [A, B] ¦ let x: [string, number] = ["a", 1]
%- Object ¦ { a: A; b?: B } ¦ let x: { a: number } = { a: 1 }
%- Object with free keys ¦ Record<string, T> ¦ let x: Record<string, number> = {}
%- Function ¦ (a: A) => R ¦ let f: (n: number) => string = String
%- Map, Set ¦ Map<K, V>¶Set<T> ¦ new Map<string, number>()
%- Promise ¦ Promise<T> ¦ async (): Promise<number> => 1
%- Two together ¦ A & B ¦ type C = { a: 1 } & { b: 2 }
"""##

    static let zig = ##"""
= Zig | 0.17 · runs in the app
@ Basics
|const std = @import("std");
|
|pub fn main() void {
|    const name = "Ada";
|    std.debug.print("Hello {s}\n", .{name});
|}
`// comment`: until the end of the line; there is no `/* */`. `/// text` documents what follows. Every command ends with `;`.
`const x = 5;`: can't be changed. `var y: i32 = 5;`: can be; the compiler wants `const` if it never changes.
`var a: [3]u8 = undefined;`: without a first value, to be filled before it is read.
A variable that isn't used is an error: `_ = x;` throws it away.
`std.debug.print("{d} {s}\n", .{ n, s });`: writes on the error output, good for tests. The values go in `.{ … }`.
`+ - * /`, `%`, `x += 1`: there is no `x++`. `**` and `++` repeat and join arrays known while compiling.
`== != < <= > >=`, `and`, `or`, `!`: comparisons and logic.
@ Types and numbers
`i32`, `u8`, `i64`, `u1`…: integers with the bits you want, `i` with sign, `u` without. `usize`: for indexes and lengths.
`f32`, `f64`, `bool`, `void`, `type`, `noreturn`: decimals, true or false, nothing, a type, never returns.
`comptime_int`: the type of a number written in the code: it fits where there is space.
`'a'` is a number (`u8`), `1_000_000`, `0xff`, `0b101`: ways to write numbers.
A result that is too big stops the program: `+%` starts again from the other side, `+|` stops at the limit.
# Conversions
`@as(i64, x)`: gives a type; smaller to bigger is automatic. `@intCast(x)`: to a smaller integer, stops if it doesn't fit.
`@floatFromInt(n)`: integer to decimal. `@intFromFloat(x)`: decimal to integer, cuts the decimals.
`@truncate(x)`: only the last bits. `@intFromEnum(e)`, `@enumFromInt(n)`, `@intFromBool(b)`.
|const n: i32 = 7;
|const half = @as(f64, @floatFromInt(n)) / 2;      // 3.5
|const whole: i32 = @intFromFloat(half);           // 3
|const small: u8 = @intCast(n);
`@divTrunc(a, b)`, `@divFloor(a, b)`, `@mod(a, b)`, `@rem(a, b)`: division and remainder with signed variables.
`@abs(x)`, `@min(a, b)`, `@max(a, b)`, `@sqrt(x)`, `@floor(x)`, `@round(x)`: always there.
`std.math.pow(f64, x, y)`, `std.math.pi`, `std.math.maxInt(i32)`, `std.math.clamp(x, lo, hi)`: from the library.
`std.math.add(u8, a, b)`: gives `error.Overflow` instead of stopping.
@ Conditions and loops
|if (a > b) {
|    print("bigger\n", .{});
|} else if (a == b) {
|    print("equal\n", .{});
|} else {
|    print("smaller\n", .{});
|}
`const x = if (cond) a else b;`: a condition inside an expression.
|for (0..3) |i| print("{d} ", .{i});              // 0 1 2
|for ([_]u8{ 5, 6 }, 0..) |x, i| print("{d} {d}\n", .{ i, x });
|
|var list = [_]i32{ 1, 2, 3 };
|for (&list) |*x| x.* *= 2;                       // changes them
|
|var i: u32 = 0;
|while (i < 10) : (i += 1) {
|    if (i == 2) continue;
|    if (i == 5) break;
|}
--
|const n: u8 = 7;
|const kind = switch (n) {
|    0 => "zero",
|    1, 2, 3 => "small",
|    4...9 => "medium",
|    else => "big",
|};
|const found = for ([_]u8{ 1, 5 }) |x| {
|    if (x == 5) break true;
|} else false;                                    // no break
`outer: for (…) |x| { … break :outer; }`: leaves the outside loop. `const v = blk: { … break :blk 5; };`: a value from a block.
@ Functions
|fn area(w: f64, h: f64) f64 {
|    return w * h;
|}
|fn swap(a: *i32, b: *i32) void {                 // the originals
|    const t = a.*;
|    a.* = b.*;
|    b.* = t;
|}
|fn biggest(comptime T: type, a: T, b: T) T {     // for any type
|    return if (a > b) a else b;
|}
|fn double(x: anytype) @TypeOf(x) {
|    return x * 2;
|}
The parameters can't be changed. `pub`: can be used from other files, with `const m = @import("m.zig");`.
`defer f();`: runs at the end of the block, the last one first. `errdefer f();`: only if an error is returned.
`*const fn (i32) i32`: the type of a function passed as a value.
@ Optional values and errors
|var name: ?[]const u8 = null;
|print("{s}\n", .{name orelse "none"});           // default
|name = "Ada";
|if (name) |n| print("{s}\n", .{n}) else print("missing\n", .{});
|const sure = name.?;                             // stops if null
--
|const MyError = error{ TooSmall, TooBig };
|
|fn check(n: i32) MyError!i32 {                   // error or i32
|    if (n < 0) return error.TooSmall;
|    if (n > 100) return MyError.TooBig;
|    return n;
|}
|fn sum() !i32 {                                  // any error
|    const a = try check(5);                      // passes it on
|    const b = check(-1) catch 0;                 // default
|    const c = check(500) catch |err| switch (err) {
|        error.TooSmall => 1,
|        error.TooBig => 2,
|    };
|    return a + b + c;
|}
`if (f()) |value| { … } else |err| { … }`: both cases. `@errorName(err)`: the name of the error.
`while (it.next()) |x| { … }`: until it gives `null`. `unreachable`: it can't get here. `@panic("message")`: stops.
@ Arrays, slices and pointers
`[3]i32{ 1, 2, 3 }`, `[_]i32{ 1, 2, 3 }`: array, the size is part of the type. `@splat(0)`: all equal.
`a.len`, `a[i]`, `a[a.len - 1]`: size, an item, the last one. Outside: the program stops.
`a[1..3]`, `a[1..]`, `&a`: a slice, a view of the items without copying. `[]i32` can change them, `[]const i32` can't.
`[2][3]i32`: rows and columns, `m[i][j]`. `@memcpy(to, from)`, `@memset(a, 0)`: copy, fill.
`*T` pointer to one, `p.*` its value, `&x` the address. `[*]T` to many, `[*:0]const u8` a string of C.
|var a = [_]i32{ 3, 1, 2 };
|std.mem.sort(i32, &a, {}, std.sort.asc(i32));
|std.mem.reverse(i32, &a);
|const zeros: [5]u8 = @splat(0);
`std.mem.eql(T, a, b)`: same items? `std.mem.findScalar(T, a, x)`: position or `null`. `std.mem.max(T, a)`, `std.mem.min(T, a)`.
|const Person = struct { name: []const u8, age: u8 };
|fn younger(_: void, a: Person, b: Person) bool {
|    return a.age < b.age;
|}
|fn sortPeople(list: []Person) void {
|    std.mem.sort(Person, list, {}, younger);
|}
@ Strings
A string is `[]const u8`, a list of bytes. `s.len` counts the bytes. `==` doesn't work: `std.mem.eql(u8, a, b)`.
`\\` at the start of every line: a string on more lines.
`std.mem.find(u8, s, t)`, `std.mem.startsWith(u8, s, t)`, `std.mem.endsWith(u8, s, t)`: position or `null`, starts, ends.
`std.mem.trim(u8, s, " \n")`, `std.mem.count(u8, s, t)`: without those characters at the ends, how many.
`std.ascii.toUpper(c)`, `std.ascii.isDigit(c)`, `std.ascii.eqlIgnoreCase(a, b)`: for one character, equal in any case.
`std.fmt.parseInt(i32, s, 10)`, `std.fmt.parseFloat(f64, s)`: string to number, with an error.
`std.unicode.utf8CountCodepoints(s)`: how many characters.
|var it = std.mem.splitScalar(u8, "one,two", ',');
|while (it.next()) |part| print("{s}\n", .{part});
|
|var words = std.mem.tokenizeAny(u8, "a  b\n", " \n");
|while (words.next()) |w| print("{s}\n", .{w});
|
|var buffer: [50]u8 = undefined;
|const text = try std.fmt.bufPrint(&buffer, "{s}-{d}", .{ "a", 5 });
|const longer = try std.fmt.allocPrint(gpa, "{s}!", .{text});
|defer gpa.free(longer);
|const joined = try std.mem.concat(gpa, u8, &.{ "a", "b" });
|defer gpa.free(joined);
# What goes in `{}`
`{d}` number, `{s}` string, `{c}` character, `{x}` hexadecimal, `{b}` binary, `{any}` anything, `{t}` name of an enum or an error, `{?d}` optional.
`{d:.2}` 2 decimals, `{d:5}` at least 5 characters, `{d:0>5}` with zeros, `{s:<10}` left, `{s:^10}` center. `{{` writes `{`.
@ Memory
Zig has no garbage collector: who needs memory receives an allocator, and gives the memory back.
|pub fn main(init: std.process.Init) !void {
|    const gpa = init.gpa;                        // finds leaks
|    const list = try gpa.alloc(i32, 10);
|    defer gpa.free(list);
|    @memset(list, 0);
|
|    const one = try gpa.create(i32);
|    defer gpa.destroy(one);
|    one.* = 5;
|
|    const arena = init.arena.allocator();        // freed at the end
|    const copy = try arena.dupe(i32, list);
|    std.debug.print("{d}\n", .{copy.len});
|}
`gpa.realloc(list, 20)`: changes the size. `std.heap.ArenaAllocator.init(gpa)`, then `defer arena.deinit();`: frees everything together.
`std.testing.allocator`: in the tests, fails if some memory isn't freed.
@ Lists and maps
|var list: std.ArrayList(i32) = .empty;
|defer list.deinit(gpa);
|try list.append(gpa, 1);
|try list.appendSlice(gpa, &.{ 2, 3 });
|try list.insert(gpa, 0, 9);
|_ = list.orderedRemove(1);                       // by position
|const last = list.pop();                         // ?i32
|for (list.items) |x| print("{d} ", .{x});
`list.items`: the items, a slice. `list.swapRemove(i)`: faster, puts the last one there. `list.clearRetainingCapacity()`: empties it.
|var ages = std.StringHashMap(u8).init(gpa);
|defer ages.deinit();
|try ages.put("Ada", 36);                         // adds or changes
|if (ages.get("Ada")) |age| print("{d}\n", .{age});
|_ = ages.remove("Bo");                           // was it there?
|
|var it = ages.iterator();
|while (it.next()) |e|
|    print("{s} {d}\n", .{ e.key_ptr.*, e.value_ptr.* });
|
|var counts = std.AutoHashMap(u8, u32).init(gpa); // other keys
|defer counts.deinit();
|for ("banana") |c| {
|    const e = try counts.getOrPutValue(c, 0);
|    e.value_ptr.* += 1;
|}
`m.contains(k)`, `m.count()`, `m.keyIterator()`, `m.valueIterator()`: is it there, how many, only keys, only values.
@ Structs, enums and unions
|const Point = struct {
|    x: f64 = 0,
|    y: f64 = 0,
|
|    const origin: Point = .{};                   // of the type
|
|    pub fn init(x: f64, y: f64) Point {
|        return .{ .x = x, .y = y };
|    }
|    pub fn length(self: Point) f64 {
|        return @sqrt(self.x * self.x + self.y * self.y);
|    }
|    pub fn move(self: *Point, dx: f64) void {    // changes it
|        self.x += dx;
|    }
|};
`const p: Point = .{ .x = 1 };`: the missing fields take their default. `p.length()` is `Point.length(p)`.
`struct { f64, []const u8 }`: a tuple: `t[0]`, or `const a, const b = t;`. `@This()`: the type being written.
|const Color = enum { red, blue };
|const Level = enum(u8) { low = 1, high = 10 };
|
|const Shape = union(enum) {
|    circle: f64,
|    box: struct { w: f64, h: f64 },
|    none,
|
|    fn area(self: Shape) f64 {
|        return switch (self) {
|            .circle => |r| 3.14 * r * r,
|            .box => |b| b.w * b.h,
|            .none => 0,
|        };
|    }
|};
|const s: Shape = .{ .box = .{ .w = 2, .h = 3 } };
`@tagName(c)`: the name as a string. `std.meta.stringToEnum(Color, "red")`: from the string, or `null`.
@ While compiling
|fn Stack(comptime T: type) type {                 // makes a type
|    return struct {
|        items: [10]T = undefined,
|        len: usize = 0,
|
|        pub fn push(self: *@This(), x: T) void {
|            self.items[self.len] = x;
|            self.len += 1;
|        }
|    };
|}
|const table = blk: {                              // made once
|    var t: [5]u32 = undefined;
|    for (&t, 0..) |*x, i| x.* = i * i;
|    break :blk t;
|};
`comptime f()`: does the work while compiling. `inline for`: repeats the code, for lists of types.
`@TypeOf(x)`, `@typeInfo(T)`, `@typeName(T)`, `@hasField(T, "x")`, `@field(x, "name")`: to look inside a type.
`@compileError("message")`, `@embedFile("a.txt")`: your own error, the content of a file in the program.
@ Input, output and files
|pub fn main(init: std.process.Init) !void {
|    const io = init.io;
|    var out_buffer: [1024]u8 = undefined;
|    var out_file = std.Io.File.stdout().writer(io, &out_buffer);
|    const out = &out_file.interface;
|    var in_buffer: [1024]u8 = undefined;
|    var in_file = std.Io.File.stdin().reader(io, &in_buffer);
|    const in = &in_file.interface;
|
|    try out.print("Name? ", .{});
|    try out.flush();                             // or nothing shows
|    while (try in.takeDelimiter('\n')) |line|
|        try out.print("Hello {s}\n", .{line});
|    try out.flush();
|}
--
|const dir = std.Io.Dir.cwd();
|try dir.writeFile(io, .{ .sub_path = "a.txt", .data = "one\ntwo\n" });
|const all = try dir.readFileAlloc(io, "a.txt", gpa, .limited(1 << 20));
|defer gpa.free(all);
|print("{s}", .{all});
|try dir.deleteFile(io, "a.txt");
`dir.createFile(io, p, .{})`, `dir.openFile(io, p, .{})`, then `defer f.close(io);`: write and read a bit at a time.
`dir.createDirPath(io, p)`, `dir.access(io, p, .{})`, `dir.openDir(io, p, .{ .iterate = true })`: folders, does it exist, list.
`init.minimal.args.toSlice(arena)`: the arguments. `std.process.exit(1)`: ends.
@ JSON, random, time
|const User = struct { name: []const u8, age: u8 };
|const parsed = try std.json.parseFromSlice(User, gpa,
|    \\{"name": "Ada", "age": 36}
|, .{});
|defer parsed.deinit();
|print("{s}\n", .{parsed.value.name});
|print("{f}\n", .{std.json.fmt(parsed.value, .{})});
|
|var prng = std.Random.DefaultPrng.init(42);
|const random = prng.random();
|const dice = random.intRangeAtMost(u8, 1, 6);
`random.float(f64)`, `random.shuffle(T, list)`, `random.boolean()`: decimal in [0, 1), shuffle, yes or no.
`try io.sleep(.fromMilliseconds(100), .awake)`: waits. `std.Io.Timestamp.now(io, .awake)`: a clock.
@ Tests and commands
|test "adding" {
|    try std.testing.expectEqual(@as(i32, 4), 2 + 2);
|    try std.testing.expect(3 > 2);
|    try std.testing.expectEqualStrings("a", "a");
|    try std.testing.expectError(error.Bad, fail());
|}
|fn fail() !void {
|    return error.Bad;
|}
`zig run a.zig`, `zig test a.zig`, `zig fmt a.zig`: run, run the tests, tidy. `-O ReleaseFast`: faster, without checks.
# Common errors
`local variable is never mutated`: write `const`. `unused local constant`: use it or write `_ = x;`.
`expected type 'u8', found 'i32'`: a conversion is missing. `error is ignored`: write `try` or `catch`.
`expected error union type`: the function with `try` must return `!T`.
`index out of bounds`, `integer overflow`: the program stops and says the line.
`memory address leaked`: a `free` or a `deinit` is missing.
% The main operations on containers
%: Operation ¦ Slice / array ¦ ArrayList ¦ HashMap
%- Create ¦ [_]i32{ 1, 2 } ¦ var l: std.ArrayList(i32) = .empty; ¦ std.AutoHashMap(K, V).init(gpa)
%- Free ¦ gpa.free(s) ¦ l.deinit(gpa) ¦ m.deinit()
%- How many ¦ s.len ¦ l.items.len ¦ m.count()
%- Read ¦ s[i] ¦ l.items[i] ¦ m.get(k)
%- Change ¦ s[i] = x ¦ l.items[i] = x ¦ try m.put(k, x)
%- Add ¦  ¦ try l.append(gpa, x)¶try l.insert(gpa, i, x) ¦ try m.put(k, x)
%- Remove ¦  ¦ l.orderedRemove(i)¶l.pop() ¦ m.remove(k)
%- Contains? ¦ std.mem.findScalar(T, s, x) != null ¦ ~the same on `l.items`~ ¦ m.contains(k)
%- Walk ¦ for (s, 0..) |x, i| ¦ for (l.items) |x| ¦ var it = m.iterator();¶while (it.next()) |e|
%- Sort ¦ std.mem.sort(T, s, {}, f) ¦ std.mem.sort(T, l.items, {}, f) ¦ 
%- Copy ¦ gpa.dupe(T, s) ¦ l.clone(gpa) ¦ m.clone()
"""##

    static func text(_ id: String) -> String {
        switch id {
        case "c": return c
        case "cpp": return cpp
        case "csharp": return csharp
        case "css": return css
        case "go": return go
        case "html": return html
        case "java": return java
        case "javascript": return javascript
        case "kotlin": return kotlin
        case "lua": return lua
        case "perl": return perl
        case "php": return php
        case "python": return python
        case "r": return r
        case "ruby": return ruby
        case "rust": return rust
        case "sql": return sql
        case "swift": return swift
        case "typescript": return typescript
        case "zig": return zig
        default: return ""
        }
    }
}
