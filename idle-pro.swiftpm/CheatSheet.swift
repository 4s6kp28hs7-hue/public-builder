import SwiftUI
import UIKit

// MARK: - Helpers

private func csHex(_ v: UInt32) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255,
          green: Double((v >> 8) & 0xFF) / 255,
          blue: Double(v & 0xFF) / 255)
}

fileprivate extension Color {
    func csLighter(_ t: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r + (1 - r) * t),
                     green: Double(g + (1 - g) * t),
                     blue: Double(b + (1 - b) * t))
    }
}

// Mini markup: `code`  ~italic~  @bold@   (¶ = new line inside a table cell)
enum Markup {
    // The same text without markup symbols (used for searching)
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "~", with: "")
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: "¶", with: " ")
    }
    
    static func attr(_ s: String, size: CGFloat = 14, weight: Font.Weight = .regular,
                     text: Color, code: Color, highlight: [String] = []) -> AttributedString {
        var out = AttributedString()
        var buf = ""
        var inCode = false
        var italic = false
        var bold = false
        
        func flush() {
            guard !buf.isEmpty else { return }
            var run = AttributedString(buf)
            if inCode {
                run.font = .system(size: size - 1, weight: weight == .regular ? .regular : .semibold,
                                   design: .monospaced)
                run.foregroundColor = code
            } else {
                var f = Font.system(size: size, weight: bold ? .bold : weight)
                if italic { f = f.italic() }
                run.font = f
                run.foregroundColor = text
            }
            out.append(run)
            buf = ""
        }
        
        for ch in s {
            if ch == "`" { flush(); inCode.toggle() }
            else if !inCode && ch == "~" { flush(); italic.toggle() }
            else if !inCode && ch == "@" { flush(); bold.toggle() }
            else { buf.append(ch) }
        }
        flush()
        
        // Highlight every occurrence of every search term
        for term in highlight where !term.isEmpty {
            var ranges: [Range<AttributedString.Index>] = []
            var start = out.startIndex
            while start < out.endIndex,
                  let r = out[start...].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                ranges.append(r)
                start = r.upperBound
            }
            for r in ranges {
                out[r].backgroundColor = Color(red: 0.92, green: 0.45, blue: 0.0).opacity(0.55)
                out[r].foregroundColor = Color.white
            }
        }
        return out
    }
}

enum CSSearch {
    static func terms(_ q: String) -> [String] {
        q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
    
    // All words must be present (in any order)
    static func matches(_ s: String, _ terms: [String]) -> Bool {
        terms.allSatisfy { s.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

// MARK: - Model

struct CSPart: Identifiable {
    let title: String
    let items: [String]
    var spacing: CGFloat = 9
    var footnote: String? = nil
    var id: String { title }
}

struct CSGroup: Identifiable {
    let color: Color
    let parts: [CSPart]
    var id: String { parts.first?.title ?? "" }
}

struct CSResult {
    var groups: [CSGroup]
    var rows: [Int]
    var count: Int
}

// MARK: - Content (from "Prontuario Python", Politecnico di Torino)

enum CheatData {
    static let legend = CSGroup(color: csHex(0x606060), parts: [
        CSPart(title: "Legenda (tipi degli argomenti/oggetti accettati)", items: [
            #"`s`, `s1`: stringa"#,
            #"`a`, `b`, `c`, `...`: intero o float"#,
            #"`i`, `j`, `k`, `n`: intero"#,
            #"`x`: qualsiasi"#,
            #"`l`, `l1`: lista"#,
            #"`d`: dizionario"#,
            #"`t`, `t1`: set"#,
            #"`u`, `u1`: tupla"#,
            #"`seq`: sequenza (lista, tupla, stringa)"#,
            #"`cont`: contenitore (lista, tupla, stringa, set, dict)"#
        ], spacing: 5)
    ])
    
    static let math = CSGroup(color: csHex(0x8F6030), parts: [
        CSPart(title: "Matematica", items: [
            #"`abs(a)` = |a|"#,
            #"`round(a)`, `round(a, n)`: arrotonda il valore di `a` all’intero più vicino o ad `n` cifre decimali"#,
            #"`floor(a)`/`ceil(a)`: ⌊a⌋ / ⌈a⌉"#,
            #"`trunc(a)`: elimina parte frazionaria"#
        ]),
        CSPart(title: "`import math` ↘", items: [
            #"`math.sin(a)`, `cos(a)`, `tan(a)`, `exp(a)`, `log(a)`, `sqrt(a)`. Possono sollevare `ValueError`"#,
            #"`math.isclose(a, b, rel_tol, abs_tol)`: restituisce `True` se |a - b| è minore o uguale di `rel_tol` (tolleranza relativa) o `abs_tol` (tolleranza assoluta)."#
        ]),
        CSPart(title: "`import random` ↘", items: [
            #"`random.random()`: restituisce un numero casuale float nell’intervallo [0,1)."#,
            #"`random.randint(i, j)`: restituisce un numero intero casuale tra `i` e `j` (estremi compresi)."#,
            #"`random.uniform(a, b)`: restituisce un numero reale casuale tra `a` e `b` (estremi compresi)."#,
            #"`random.choice(seq)`: restituisce un elemento qualsiasi della sequenza `seq`."#,
            #"`random.shuffle(seq)`: rimescola in ordine casuale gli elementi della sequenza `seq`."#
        ])
    ])
    
    static let common = CSGroup(color: csHex(0x0000C8), parts: [
        CSPart(title: "Operazioni comuni", items: [
            #"`print(x, x, x, ..., sep='␣', end='\n')`: `sep` è il carattere separatore tra i valori (default spazio), `end` il carattere finale (default a capo)"#,
            #"`input(s)`: restituisce una stringa con le info inserite da tastiera (senza `'\n'`). `s` è il messaggio iniziale."#,
            #"`range(i, j, k)`: crea una sequenza di interi che parte da `i` (compreso, default `0`), arriva fino a `j` (escluso, obbligatorio), con passo `k` (default `1`)."#
        ]),
        CSPart(title: "`from pprint import pprint` ↘", items: [
            #"`pprint(...)` come `print`, ma è più ordinato (pretty print) in caso di strutture dati complesse."#
        ]),
        CSPart(title: "Per tutti i contenitori `cont`:", items: [
            #"`len(cont)`: restituisce il numero di elementi."#,
            #"`x in cont`: restituisce `True` se l’elemento `x` è presente in `cont`, `False` altrimenti."#,
            #"`sum(cont)`: restituisce la somma dei valori."#,
            #"`max(cont)` / `min(cont)`: restituisce l’elemento maggiore/minore (in caso di dati strutturati, vedere `itemgetter`)"#,
            #"`cont.clear()`: elimina tutti gli elementi."#,
            #"`sorted(cont)`: restituisce una nuova lista contenente gli elementi di `cont` ordinati. Supporta tutte le opzioni avanzate di `list.sort()`."#
        ]),
        CSPart(title: "Per tutte le sequenze `seq`:", items: [
            #"`seq.count(x)`: restituisce quante volte `x` è presente in `seq`."#,
            #"`seq[i]`: restituisce l’elemento di indice `i` (`i<len(seq)`, altrimenti `IndexError`). Se `i<0`, parte dal fondo."#,
            #"`seq[i:j]`: restituisce una sottosequenza con gli elementi consecutivi di `seq`, dalla posizione `i` (compresa, default=`0`) fino alla posizione `j` (esclusa, default=`len(seq)`)."#,
            #"`seq[i:j:k]`: usa `k` come “passo” per selezionare gli elementi. Se `k<0` e `i>j` va all’indietro."#
        ])
    ])
    
    static let strings = CSGroup(color: csHex(0x94BF00), parts: [
        CSPart(title: "Stringhe", items: [
            #"`int(s)`: converte `s` in intero. Eccezione: `ValueError`."#,
            #"`float(s)`: converte `s` in float. Eccezione: `ValueError`."#,
            #"`str(x)`: converte `x` in stringa."#,
            #"`ord(s)`: restituisce codice Unicode (intero) di `s[0]`."#,
            #"`chr(i)`: restituisce carattere corrispondente a codice Unicode `i`. Eccezione: `ValueError`."#,
            #"`s+s1`: crea e restituisce una nuova stringa concatenando due stringhe."#,
            #"`s*n`: crea e restituisce una nuova stringa concatenando `n` volte la stessa stringa."#,
            #"`s.lower()` / `s.upper()`: restituisce la versione minuscola/maiuscola di `s`."#,
            #"`s.replace(s1, s2)` / `s.replace(s1, s2, n)`: restituisce una nuova versione di `s` in cui ogni occorrenza di `s1` è sostituita da `s2`. Se è presente `n`, sostituisce al massimo `n` occorrenze."#,
            #"`s.lstrip()` / `s.lstrip(s1)`: restituisce una nuova versione di `s` in cui i caratteri di spaziatura (spazi, tab, newline) sono eliminati dall’inizio di `s`. Se è presente `s1`, vengono eliminati i caratteri presenti in essa invece dei caratteri di spaziatura."#,
            #"`s.rstrip()` / `s.rstrip(s1)`: Come `lstrip`, ma i caratteri vengono eliminati dalla fine di `s`."#,
            #"`s.strip()` / `s.strip(s1)`: Come `lstrip`, ma i caratteri vengono eliminati tanto all’inizio quanto alla fine."#,
            #"`s1 in s`: restituisce `True` se `s` contiene `s1` come sottostringa, altrimenti `False`."#,
            #"`s.count(s1)`: restituisce il numero di occorrenze non sovrapposte di `s1` in `s`."#,
            #"`s.startswith(s1)` / `s.endswith(s1)`: restituisce `True` se `s` inizia/termina con `s1`, altrimenti `False`."#,
            #"`s.find(s1)` / `s.find(s1, i, j)`: restituisce il primo indice di `s` in cui inizia un’occorrenza di `s1`, oppure `-1` se non c’è. Se presenti `i` e `j`, ricerca in `s[i:j]`."#,
            #"`s.index(s1)` / `s.index(s1, i, j)`: come `find`, ma se non presente solleva `ValueError`."#,
            #"`s.isalnum()`: restituisce `True` se `s` contiene sole lettere o cifre e ha almeno un carattere, altrimenti `False`."#,
            #"`s.isalpha()`: restituisce `True` se `s` contiene sole lettere e ha almeno un carattere, altrimenti `False`."#,
            #"`s.isdigit()`: restituisce `True` se `s` contiene sole cifre e ha almeno un carattere, altrimenti `False`."#,
            #"`s.islower()` / `s.isupper()`: restituisce `True` se `s` contiene sole lettere minuscole/maiuscole e ha almeno un carattere, altrimenti False."#,
            #"`s.isspace()`: restituisce `True` se `s` contiene soli caratteri di spaziatura (spazi, tab e newline) e ha almeno un carattere, altrimenti `False`."#
        ]),
        CSPart(title: "Da stringhe a liste e viceversa:", items: [
            #"`s.split(sep, maxsplit=n)`: restituisce una lista di sotto-stringhe ottenute suddividendo `s` ad ogni occorrenza della stringa `sep` (separatore). Se `sep` è omesso, per default è una sequenza di caratteri di spaziatura. Se `maxsplit` è specificato, saranno fatte al massimo `n` separazioni partendo da sinistra (la lista avrà al più `n+1` elementi)."#,
            #"`s.rsplit(sep, maxsplit=n)`: come `split`, ma suddivide `s` partendo da destra."#,
            #"`s.splitlines()`: come `split`, ma usa come separatore il `'\n'`, suddivide quindi `s` in una lista contenente le singole righe di testo presenti in `s`."#,
            #"`s.join(l)`: restituisce una unica stringa contenente tutti gli elementi di `l` (che deve essere una lista di stringhe) separati dal separatore `s`."#
        ]),
        CSPart(title: "Stringhe formattate `f'{x:fmt}'`", items: [
            #"`x` è qualsiasi variabile o espressione. `fmt` sono ~codici di formattazione~, che possono contenere:"#,
            #"`< ^ >`: allineamento a sinistra, centrato, a destra"#,
            #"~width~: numero che indica quanti caratteri in totale deve occupare il valore. Default: quanto basta."#,
            #"`.`~precision~: numero di cifre decimali (se float) o massimo numero di caratteri (se non numerico)."#,
            #"~formato~: `s` stringa, `d` intero decimale, `f` numero reale, `g` numero reale in notazione scientifica"#,
            #"Esempio: `f'{n:5d} {a:7.2f} {s:>10s}'`"#
        ])
    ])
    
    static let lists = CSGroup(color: csHex(0x8E0032), parts: [
        CSPart(title: "Liste", items: [
            #"`[]`: crea e restituisce una nuova lista vuota"#,
            #"`[x, ..., x]`: restituisce una nuova lista con gli elementi forniti."#,
            #"`list(cont)`: restituisce una ~nuova~ lista contenente tutti gli elementi del contenitore `cont`."#,
            #"`l * n`: restituisce una nuova lista replicando gli elementi di `l` per `n` volte."#,
            #"`l + l1`: restituisce una nuova lista concatenando gli elementi di `l` ed `l1`."#,
            #"`l == l1`: restituisce `True` se le due liste contengono gli stessi elementi, nello stesso ordine, altrimenti `False`."#,
            #"`l.pop()`: rimuove l’ultimo elemento e lo restituisce."#,
            #"`l.pop(i)`: rimuove l’elemento nella posizione `i` e lo restituisce. Gli elementi seguenti sono spostati indietro di un posto."#,
            #"`l.insert(i, x)`: inserisce `x` nella posizione `i` in `l`. Gli elementi da quella posizione in poi sono spostati avanti di un posto."#,
            #"`l.append(x)`: aggiunge `x` in coda alla lista `l`."#,
            #"`l.count(x)`: restituisce il numero di occorrenze di `x` in `l`"#,
            #"`l.index(x)`: restituisce la posizione della prima occorrenza di `x` in `l`. L’elemento deve essere presente in lista, altrimenti solleva `ValueError`."#,
            #"`l.index(x, i, j)`: restituisce la posizione della prima occorrenza di `x` nella porzione di lista `l[i:j]`. La posizione restituita è riferita dall’inizio della lista. Se non trovata, solleva `ValueError`."#,
            #"`l.remove(x)`: rimuove l’elemento di valore `x` dalla lista e sposta indietro di un posto tutti gli elementi che lo seguono. L’elemento deve essere presente in lista, altrimenti solleva `ValueError`."#,
            #"`l.extend(l1)`: aggiunge tutti gli elementi della lista `l1` alla lista `l`."#,
            #"`l.reverse()`: rovescia l’ordine degli elementi nella lista `l`."#,
            #"`l.copy()` o `list(l)`: restituisce una nuova lista, copia della lista `l`."#,
            #"`l.sort(reverse=False)`: ordina gli elementi della lista dal più piccolo al più grande. Se si specifica `reverse=True`, ordina in ordine inverso."#,
            #"`enumerate(l)`: restituisce una lista di tuple di tipo `[(indice, valore1), (indice2, valore2), ...]`, permettendo di iterare contemporaneamente su indici e valori di `l`."#
        ]),
        CSPart(title: "`from operator import itemgetter` ↘", items: [
            #"`l.sort(key=itemgetter('k'))`: ordina una lista di ~dizionari~ in base al valore del campo con chiave `k`. Si possono specificare anche più chiavi di ordinamento: `l.sort(key=itemgetter('k1', 'k2'))`."#,
            #"`l.sort(key=itemgetter(n))`: ordina una lista di ~liste~ o di ~tuple~ in base al valore dell’elemento di indice `n`. Si possono specificare anche più chiavi di ordinamento: `l.sort(key=itemgetter(n1, n2))`. Utile anche quando la lista `l` è il risultato della funzione `enumerate()` o `dict.items()`."#,
            #"`max/min(l, key=itemgetter('k'))` : in una lista di ~dizionari~, restituisce l’elemento il cui valore del campo con chiave `k` è maggiore/minore."#,
            #"`max/min(l, key=itemgetter(n))`: in una lista di ~liste~ o ~tuple~, restituisce l’elemento il cui valore del campo di indice `n` è maggiore/minore. Utile anche quando la lista `l` è il risultato della funzione `enumerate()` o `dict.items()`."#,
            #"~Nota 1~: `reverse` e `key` si possono combinare. In caso di chiavi multiple, esse vengono considerate tutte nello stesso verso (crescente o decrescente)."#,
            #"~Nota 2~: `l.sort()` e `sorted(cont)` implementano un algoritmo ~stabile~ (elementi con chiave uguale mantengono l’ordine). Si possono creare ordinamenti complessi con chiamate successive di `sort`/`sorted`, dalla chiave meno importante a quella principale."#
        ])
    ])
    
    static let tuples = CSGroup(color: csHex(0x6E6A1E), parts: [
        CSPart(title: "Tuple", items: [
            #"`()`: crea e restituisce una nuova tupla vuota"#,
            #"`(x, ..., x)`: restituisce una nuova tupla con gli elementi forniti."#,
            #"`(x,)`: nel caso di un solo elemento, è obbligatoria la virgola"#,
            #"Sono supportate tutte le funzioni e metodi delle liste che non modificano il valore della tupla: `u[i]`, `u+u1`, `x in u`, `u.index(x)`, `sorted(u)`, `enumerate(u)`"#
        ])
    ])
    
    static let sets = CSGroup(color: csHex(0x00605C), parts: [
        CSPart(title: "Insiemi", items: [
            #"`set()`: restituisce un nuovo insieme vuoto."#,
            #"`set(cont)`: restituisce un nuovo insieme che contiene una copia di `cont` (senza duplicati)."#,
            #"`{x, x, ..., x}`: restituisce un nuovo insieme che contiene gli elementi indicati (senza duplicati)."#,
            #"`t.add(x)`: aggiunge un nuovo elemento all’insieme `t`. Se l’elemento è già presente, non succede nulla."#,
            #"`t.discard(x)`: elimina l’elemento dall’insieme `t`. Se l’elemento non appartiene all’insieme, non ha effetto."#,
            #"`t.remove(x)`: come `discard`, ma se l’elemento non è presente solleva `KeyError`."#,
            #"`t == t1`: determina se l’insieme `t` è uguale all’insieme `t1`."#,
            #"`t.issubset(t1)` o `t<=t1`: determina se `t` ⊆ `t1`."#,
            #"`t.issuperset(t1)` o `t>=t1`: determina se `t` ⊇ `t1`."#,
            #"`t.isdisjoint(t1)`: restituisce `True` se l’intersezione degli insiemi `t` e `t1` è nulla."#,
            #"`t.union(t1)` o `t|t1`: restituisce un nuovo insieme pari a `t` ∪ `t1`."#,
            #"`t.intersection(t1)` o `t&t1`: restituisce un nuovo insieme pari a `t` ∩ `t1`."#,
            #"`t.difference(t1)` o `t-t1`: restituisce un nuovo insieme che contiene gli elementi che appartengono a `t` ma non a `t1`."#,
            #"`t.symmetric_difference(t1)` o `t^t1`: restituisce un nuovo insieme che contiene gli elementi presenti in uno solo degli insiemi e non in entrambi (x-or)."#,
            #"`t.copy()` o `set(t)`: restituisce una copia dell’insieme `t`."#
        ])
    ])
    
    static let dicts = CSGroup(color: csHex(0xBF5F00), parts: [
        CSPart(title: "Dizionari", items: [
            #"`k` = chiave: stringa, numero, tupla"#,
            #"`dict()`: restituisce un nuovo dizionario vuoto."#,
            #"`{}`: restituisce un nuovo dizionario vuoto."#,
            #"`{k:x, ..., k:x}`: restituisce un nuovo dizionario contenente le coppie chiave/valore specificate."#,
            #"`k in d`: restituisce `True` se la chiave `k` appartiene al dizionario `d`, altrimenti `False`."#,
            #"`d[k] = x`: aggiunge una nuova coppia chiave/valore al dizionario `d`, se `k` non è già presente, altrimenti modifica il valore associato alla chiave `k`."#,
            #"`d[k]`: restituisce il valore associato alla chiave `k`, se è presente in `d`, altrimenti solleva `KeyError`."#,
            #"`d.get(k, x)`: restituisce il valore associato alla chiave `k`, se è presente in `d`, altrimenti restituisce il valore di default `x`."#,
            #"`d.pop(k)`: elimina da `d` la chiave `k` e il valore ad essa associato; se non è presente, solleva `KeyError`. Restituisce il valore eliminato."#,
            #"`d.items()`: restituisce una listaᵃ di tuple `(k,x)` di tutti gli elementi di `d`, in ordine di inserimento."#,
            #"`d.values()`: restituisce una listaᵃ contenente tutti i valori presenti in `d`."#,
            #"`d.keys()`: restituisce una listaᵃ con le chiavi del dizionario, in ordine di inserimento."#,
            #"`sorted(d)`: restituisce una lista ordinata delle chiavi del dizionario."#,
            #"`sorted(d.items())`: restituisce una lista, ordinata per chiave, di tuple `(k,x)` degli elementi di `d`."#,
            #"`d.copy()` o `dict(d)`: restituisce una copia del dizionario."#
        ], footnote: #"ᵃper la precisione, restituisce una ~vista~, che può essere convertita in lista con `list(...)` o che può essere iterata con un ciclo `for...in`"#)
    ])
    
    static let files = CSGroup(color: csHex(0x3390BF), parts: [
        CSPart(title: "File", items: [
            #"`f = open(s, modalita, encoding='utf-8')`: apre il file di nome `s`. `modalita`: `'r'` lettura, `'w'` scrittura di un file nuovo, `'a'` scrittura in coda a un file. Restituisce un “oggetto file” `f`. Eccezioni: `FileNotFoundError` se il file non esiste, in generale `OSError`."#,
            #"`f.close()`: chiude il file `f`."#,
            #"`f.readline()`: restituisce una stringa con i caratteri letti dal file `f` fino a `'\n'` (compreso). Restituisce `""` se a fine file."#,
            #"`f.read(num)`: restituisce una stringa con (al massimo) `num` caratteri letti dal file `f`. Senza argomenti restituisce l’intero file come un’unica stringa."#,
            #"`f.readlines()`: restituisce il contenuto dell’intero file sotto forma di lista di stringhe, una per riga."#,
            #"`f.write(s)`: scrive `s` nel file `f`. ~Nota~: non aggiunge automaticamente il fine linea `'\n'`."#,
            #"`print(..., file=f)`: come `print`, ma scrive nel file `f` anziché su schermo."#
        ]),
        CSPart(title: "`import csv` ↘", items: [
            #"`csv.reader(f)`: restituisce un oggetto 'CSV reader', su cui iterare con un ciclo `for`, che restituisce ad ogni iterazione una lista i cui elementi sono i campi della prossima riga del file `f`."#,
            #"`csv.DictReader(f, fieldnames=[...])`: restituisce un oggetto 'CSV dictionary reader', su cui iterare con un ciclo `for`, che restituisce ad ogni iterazione un dizionario i cui valori sono i campi della prossima riga del file `f`, e le cui chiavi sono gli elementi di `fieldnames` (o della prima riga del file, se omesso)."#,
            #"`csv.writer(f)`: restituisce un oggetto 'CSV writer' per il file `f`, aperto in scrittura. Si possono scrivere i dati una riga per volta usando il metodo `writerow(un_record)` oppure tutti insieme con `writerows(tutti_i_record)`."#,
            #"`csv.DictWriter(f, fieldnames=[...])`: restituisce un oggetto 'CSV dictionary writer', aperto in scrittura. `fieldnames` (obbligatorio) rappresenta l’ordine e i nomi delle colonne, che devono corrispondere alle chiavi del dizionario (si può usare `d.keys()`). La prima riga del file va creata con il metodo `writeheader()`, e le righe successive, contenenti i dati, si creano con il metodo `writerow(d)`"#,
            #"~Nota 1~: i file CSV dovrebbero essere sempre aperti con l’opzione `newline=''` nella funzione `open`."#,
            #"~Nota 2~: nel caso in cui i campi non siano separati dal carattere `','`, è possibile modificare il separatore usato, con il parametro `delimiter=';'`"#
        ])
    ])
    
    static let copying = CSGroup(color: csHex(0xC5BC2E), parts: [
        CSPart(title: "`import copy` ↘", items: [
            #"`copy.copy(x)`: restituisce una copia semplice (‘shallow’, superficiale) di `x`. Costruisce un nuovo contenitore e vi inserisce i riferimenti ai valori che erano presenti nell’originale (`x`)."#,
            #"`copy.deepcopy(x)`: restituisce una copia profonda (‘deep’) di `x`. Costruisce un nuovo contenitore e vi inserisce una nuova @copia@ degli oggetti che erano presenti nell’originale (`x`) (e così via con gli oggetti in essi contenuti)."#
        ])
    ])
    
    static let exceptions = CSGroup(color: csHex(0x00B800), parts: [
        CSPart(title: "Eccezioni principali", items: [
            #"`ValueError`: valore errato passato ad una funzione (es. `math.sqrt(-1)`) o errore nella conversione da stringa a numero (es. `int("x")`)"#,
            #"`IndexError`: tentativo di accesso ad una sequenza al di fuori degli indici consentiti (es. `l[len(l)]`). Attenzione: gli indici negativi (-1) non generano eccezione, in quando indicizzano la sequenza partendo dal fondo."#,
            #"`KeyError`: tentativo di accesso ad un dizionario con una chiave inesistente."#,
            #"`OSError`: errori di input-output, tipicamente nelle operazioni legate ai file, tra cui `FileNotFoundError`, `PermissionError`, `FileExistsError`."#
        ])
    ])
    
    static let groups: [CSGroup] = [
        legend, math, common, strings, lists, tuples, sets, dicts, files, copying, exceptions
    ]
    
    static let tableCols: [String] = ["str", "list", "tuple", "set", "dict"]
    
    // Schema sinottico: columns are str, list, tuple, set, dict. "¶" = new line inside a cell
    static let tableRows: [(String, [String])] = [
        ("Create", [#"`"abc"  'abc'`"#, #"`[a, b, c]`"#, #"`(a, b, c)`"#, #"`{a, b, c}`"#, #"`{a:x, b:y, c:z}`"#]),
        ("Create empty", [#"`"" ''`"#, #"`[]  list()`"#, #"`()  tuple()`"#, #"`set()`"#, #"`{}  dict()`"#]),
        ("Access `i`-th item", [#"`s[i]`"#, #"`l[i]`"#, #"`u[i]`"#, "", #"`d[k]`¶`d.get(k,default)`"#]),
        ("Modify `i`-th item", ["", #"`l[i]=x`"#, "", "", #"`d[k]=x`"#]),
        ("Add one item (modify value)", ["", #"`l.append(x)`"#, "", #"`t.add(x)`"#, #"`d[k]=x`"#]),
        ("Add one item at position (modify value)", ["", #"`l.insert(i,x)`"#, "", "", ""]),
        ("Add one item (return new value)", [#"`s+'x'`"#, #"`l+[x]`"#, #"`u+(x,)`"#, "", ""]),
        ("Join two containers (modify value)", ["", #"`l.extend(l1)`"#, "", #"`t.update(t1)`"#, ""]),
        ("Join two containers (return new value)", [#"`s+s1`"#, #"`l+l1`"#, #"`u+u1`"#, #"`t.union(t1)`  `t|t1`"#, ""]),
        ("Does it contain a value?", [#"`x in s`"#, #"`x in l`"#, #"`x in u`"#, #"`x in s`"#, #"`k in d` (search keys)¶`x in d.values()`¶(search values)"#]),
        ("Where is a value? (returns index)", [#"`s.find(x)`¶`s.index(x)`"#, #"`l.index(x)`"#, #"`u.index(x)`"#, "", ""]),
        ("Delete an item, by index", ["", #"`l.pop(i)`  `l.pop()`"#, "", "", #"`d.pop(k)`"#]),
        ("Delete an item, by value", ["", #"`l.remove(x)`"#, "", #"`t.remove(x)`¶`t.discard(x)`"#, ""]),
        ("Sort (modify value)", ["", #"`l.sort()`"#, "", "", ""]),
        ("Sort (return new @list@)", [#"`sorted(s)`"#, #"`sorted(l)`"#, #"`sorted(u)`"#, #"`sorted(t)`"#, #"`sorted(d)` (keys)¶`sorted(d.items())`"#])
    ]
    
    // Keeps only what matches ALL the search words. Empty search = everything.
    static func filtered(_ terms: [String]) -> CSResult {
        if terms.isEmpty {
            return CSResult(groups: groups, rows: Array(tableRows.indices), count: 0)
        }
        var out: [CSGroup] = []
        var count = 0
        for g in groups {
            var parts: [CSPart] = []
            for p in g.parts {
                let title = Markup.plain(p.title)
                let items = p.items.filter { CSSearch.matches(title + " " + Markup.plain($0), terms) }
                if items.isEmpty { continue }
                count += items.count
                let keepNote = items.contains { $0.contains("ᵃ") }
                parts.append(CSPart(title: p.title, items: items, spacing: p.spacing,
                                    footnote: keepNote ? p.footnote : nil))
            }
            if !parts.isEmpty { out.append(CSGroup(color: g.color, parts: parts)) }
        }
        var rows: [Int] = []
        for i in tableRows.indices {
            let r = tableRows[i]
            var text = Markup.plain(r.0)
            for c in 0..<5 where !r.1[c].isEmpty {
                text += " " + tableCols[c] + " " + Markup.plain(r.1[c])
            }
            if CSSearch.matches(text, terms) { rows.append(i) }
        }
        count += rows.count
        return CSResult(groups: out, rows: rows, count: count)
    }
}

// MARK: - Views

struct CSGroupView: View {
    let group: CSGroup
    let terms: [String]
    private var codeColor: Color { group.color.csLighter(0.62) }
    
    var body: some View {
        VStack(spacing: 0) {
            ForEach(group.parts) { part in
                VStack(alignment: .leading, spacing: 0) {
                    Text(Markup.attr(part.title, size: 14, weight: .semibold,
                                     text: .white, code: .white, highlight: terms))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(group.color)
                    VStack(alignment: .leading, spacing: part.spacing) {
                        ForEach(Array(part.items.enumerated()), id: \.offset) { pair in
                            Text(Markup.attr(pair.element, size: 14, text: Color(white: 0.84),
                                             code: codeColor, highlight: terms))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let f = part.footnote {
                            Rectangle().fill(Color.white.opacity(0.15)).frame(width: 80, height: 1)
                            Text(Markup.attr(f, size: 12, text: Color(white: 0.7), code: codeColor))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ZStack { Color(white: 0.12); group.color.opacity(0.13) })
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct CSTableView: View {
    let rows: [Int]
    let terms: [String]
    private let colW: CGFloat = 172
    private let labelW: CGFloat = 250
    private let cols: [(String, Color)] = [
        ("str", csHex(0x94BF00)), ("list", csHex(0x8E0032)), ("tuple", csHex(0x6E6A1E)),
        ("set", csHex(0x00605C)), ("dict", csHex(0xBF5F00))
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            Text("Schema sinottico delle principali operazioni sui contenitori")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9).padding(.horizontal, 10)
                .background(Color(white: 0.32))
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text("Operation")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .frame(width: labelW, alignment: .leading)
                        ForEach(cols.indices, id: \.self) { c in
                            Text(cols[c].0)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(width: colW, alignment: .leading)
                                .background(cols[c].1)
                        }
                    }
                    .background(Color(white: 0.2))
                    ForEach(rows, id: \.self) { r in
                        row(r)
                    }
                }
            }
            .background(Color(white: 0.12))
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    
    private func row(_ r: Int) -> some View {
        let item = CheatData.tableRows[r]
        return HStack(alignment: .top, spacing: 0) {
            Text(Markup.attr(item.0, size: 13, text: Color(white: 0.84), code: Color(white: 0.95),
                             highlight: terms))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(width: labelW, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            ForEach(0..<5, id: \.self) { c in
                let text = item.1[c].replacingOccurrences(of: "¶", with: "\n")
                Text(Markup.attr(text, size: 13, text: Color(white: 0.8),
                                 code: cols[c].1.csLighter(0.62), highlight: terms))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(width: colW, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(ZStack { Color(white: 0.12); cols[c].1.opacity(0.13) })
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
        }
    }
}

struct CheatSheetOverlay: View {
    // true = shown as an editor tab instead of a floating card
    var embedded: Bool = false
    let onClose: () -> Void
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    
    var body: some View {
        if embedded {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(VS.editor)
        } else {
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onClose)
                    content
                        .frame(width: max(300, min(geo.size.width - 40, 760)),
                               height: max(300, min(geo.size.height - 60, 920)))
                        .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
    
    private var content: some View {
        let terms = CSSearch.terms(query)
        let result = CheatData.filtered(terms)
        return VStack(spacing: 0) {
            header
            searchField
            Rectangle().fill(VS.border).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        Color.clear.frame(height: 0).id("top")
                        if !terms.isEmpty {
                            resultsLabel(result.count)
                        }
                        ForEach(result.groups) { g in CSGroupView(group: g, terms: terms) }
                        if !result.rows.isEmpty {
                            CSTableView(rows: result.rows, terms: terms)
                        }
                        if terms.isEmpty {
                            Text("vers. 3.2 - ultimo aggiornamento 13/01/2023")
                                .font(.caption.italic())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: query) { _, _ in proxy.scrollTo("top", anchor: .top) }
            }
        }
        // ⌘F focuses the search field (hardware keyboard)
        .overlay(alignment: .topLeading) {
            // agent: skip invisible ⌘F shortcut (Claude types in cheatSheet.search)
            Button("Find") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
    }
    
    private func resultsLabel(_ n: Int) -> some View {
        HStack(spacing: 8) {
            if n == 0 {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("No results for “\(query)”")
            } else {
                Text("\(n) result\(n == 1 ? "" : "s")")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }
    
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search functions, methods, errors…", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .agentField("cheatSheet.search", "Search the Cheat Sheet (functions, methods, errors)", text: $query,
                            submit: { searchFocused = false }, focus: { searchFocused = true })
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .agentControl("cheatSheet.clearSearch", "Clear the search") { query = "" }
            } else {
                Text("⌘F").font(.caption.weight(.medium)).foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8).frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(searchFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
        .padding(.horizontal, 18).padding(.bottom, 12)
    }
    
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "book.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cheat Sheet").font(.system(size: 20, weight: .bold))
                Text("Prontuario Python · Informatica (14BHD) · Politecnico di Torino")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !embedded {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .agentControl("cheatSheet.close", "Close the Cheat Sheet") { onClose() }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
    }
}
