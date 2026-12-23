import {run,show,line} from '../../test.mjs';
const J=(f,a,c,o={})=>run({lang:'java',file:Object.keys(f)[0],args:[],debug:null,...o},f,'',a,c);
const F={'Main.java':`import java.util.*;
public class Main {
  static int tot = 0;
  enum Col { ROSSO, BLU }
  public static void main(String[] args) {
    List<Punto> ps = new ArrayList<>();
    for (int i = 0; i < 3; i++) {
      ps.add(new Punto(i, i * 2.5));
      tot += i;
    }
    int[] v = {3, 1, 2};
    String s = "ciao\\n";
    Col c = Col.BLU;
    char ch = 'x';
    Map<String,Integer> m = new TreeMap<>(); m.put("a", 1);
    double d = ps.get(1).norma();
    ps.forEach(p -> System.out.println(p.x + tot));
    System.out.println(v[0] + s + c + ch + m + d);
  }
}
`,'Punto.java':`class Punto {
  final int x; double y;
  private static int creati;
  Punto(int x, double y) {
    this.x = x;
    this.y = y;
    creati++;
  }
  double norma() {
    double q = x * x + y * y;
    return Math.sqrt(q);
  }
  static int doppio(int k) { return k * 2; }
}
`,'Altro.java':`public class Main2 { errore }`};
let r=await J(F,[],['watches:["ps.size()","v[0]+tot","v.boh"]','over','into','eval:ps.get(1).norma()','eval:v[1]=5','eval:tot','eval:s.length()+v.length','eval:Punto.doppio(21)','eval:ps.get(2)','eval:d2','eval:v[7]','over','into','into','over','out','back','continue'],{debug:{bps:{'Main.java':[14]},first:false}});
for(const p of r.pauses)console.log(line(p)); show(r);
r=await J(F,[],['eval:tot2 = 1','eval:i = 2','eval:i','over','over','continue'],{debug:{bps:{'Main.java':[8]},first:false}});
for(const p of r.pauses)console.log(line(p)); show(r);
process.exit()
