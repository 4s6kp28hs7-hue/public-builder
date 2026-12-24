import difflib,sys; from fit import propose
CASES=[]
def show(n,f,c,**k): CASES.append((n,f,c,k.get("py",True),k.get("sel")))
plot="""import matplotlib.pyplot as plt
import numpy as np

# Intervallo
x = np.linspace(-5, 5, 1000)

# Calcolo
y_tan = np.tan(x)
y_atan = np.arctan(x)

plt.figure(figsize=(8, 6))
plt.plot(x, y_tan, label='tan(x)')
plt.plot(x, y_atan, label='arctan(x)')
plt.ylim(-5, 5)
plt.legend()
plt.show()
"""
show("whole",plot,plot.replace("y_atan = np.arctan(x)","y_atan = np.arctan(x)\ny_sin = np.sin(x)").replace("plt.ylim","plt.plot(x, y_sin, label='sin(x)')\nplt.ylim").rstrip())
show("snippet",plot,"y_atan = np.arctan(x)\ny_sin = np.sin(x)")
show("two snippets elided",plot,"# ... existing code\ny_atan = np.arctan(x)\ny_sin = np.sin(x)\n# ...\nplt.plot(x, y_atan, label='arctan(x)')\nplt.plot(x, y_sin, label='sin(x)')\n# resto del codice")
show("only new line",plot,"y_sin = np.sin(x)")
fun='''import csv

def area(r):
    return 3.14 * r * r

class Conto:
    def __init__(self, s):
        self.s = s

    def versa(self, n):
        self.s += n
        return self.s

def main():
    r = float(input("r: "))
    print(area(r))
    c = Conto(3)

main()
'''
show("function",fun,"import math\n\ndef area(r):\n    \"\"\"Area del cerchio.\"\"\"\n    return math.pi * r ** 2\n\nprint(area(3))")
show("method",fun,"def versa(self, n):\n    if n < 0:\n        raise ValueError\n    self.s += n\n    return self.s")
show("class with elision",fun,"class Conto:\n    # ... existing code\n    def preleva(self, n):\n        self.s -= n")
show("new function",fun,"def perimetro(r):\n    return 2 * 3.14 * r")
show("one def rewritten + whole big",fun,"def main():\n    r = float(input(\"r: \"))\n    if r < 0:\n        print('no')\n        return\n    print(area(r))\n    c = Conto(3)\n\nmain()")
js='''function add(a, b) {
  return a + b;
}

const list = [1, 2, 3];
for (const x of list) {
  console.log(add(x, 1));
}
'''
show("js",js,"const list = [1, 2, 3, 4];\nfor (const x of list) {\n  if (x > 2) continue;\n  console.log(add(x, 1));\n}",py=False)
show("js2",js,"function add(a, b) {\n  if (b === undefined) b = 0;\n  return a + b;\n}",py=False)
show("sel",fun,"for i in range(3):\n    self.s += n",sel="self.s += n")
show("unrelated",fun,"import os\nos.listdir()\nfoo()\nbar()\nbaz()\nqux()\nquux()")
show("input",'x = input("Age: ")\nprint(x + 1)\n','x = int(input("Age: "))\nprint(x + 1)')
show("input all changed",'x = input("Age: ")\nprint(x + 1)\n','age = int(input("Age: "))\nprint(age + 1)')

show("class adds method, no elision",fun,"class Conto:\n    def preleva(self, n):\n        self.s -= n\n        return self.s")
show("class whole rewritten",fun,"class Conto:\n    def __init__(self, s=0):\n        self.s = s\n\n    def versa(self, n):\n        self.s += n\n        return self.s\n\n    def saldo(self):\n        return self.s")
show("elided function body",fun,"def main():\n    r = float(input(\"r: \"))\n    # ... resto del codice\n    print(\"fine\")")
css="body {\n  margin: 0;\n}\n\nh1 {\n  color: red;\n  margin: 0;\n}\n"
show("css",css,"h1 {\n  color: blue;\n  margin: 0;\n}",py=False)
c="#include <stdio.h>\n\nint sq(int x) {\n    return x * x;\n}\n\nint main() {\n    for (int i = 0; i < 3; i++) {\n        printf(\"%d\", sq(i));\n    }\n    return 0;\n}\n"
show("c main",c,"int main() {\n    for (int i = 0; i < 10; i++) {\n        printf(\"%d\\n\", sq(i));\n    }\n    return 0;\n}",py=False)
dec="@app.route('/')\ndef home():\n    return 'a'\n\n\ndef f(a,\n      b):\n    return a\n"
show("decorated",dec,"@app.route('/')\ndef home():\n    return 'b'")
show("multi-line signature",dec,"def f(a, b):\n    return a + b")
show("same code",plot,plot)
show("comment kept",'# ... note\nx = 1\ny = 2\n','# ... note\nx = 1\ny = 3')

show("function cut at the end",fun,"def main():\n    r = float(input(\"Raggio: \"))\n    # ... resto del codice")
show("function cut in the middle",fun,"def main():\n    r = float(input(\"Raggio: \"))\n    # ...\n    c = Conto(5)")
