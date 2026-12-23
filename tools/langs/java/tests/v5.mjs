import {run,show,line} from '../../test.mjs';
const J=(f,a,c,o={})=>run({lang:'java',file:Object.keys(f)[0],args:[],debug:null,...o},f,o.dir||'',a,c);
let r=await J({'Main.java':`public class Main {
  static int tot; int f = 1; static final int K=3; double z; Main altro;
  static int[] v={1,2};
  void go(){
    f++;
    System.out.println(f+" "+tot+" "+v[1]+" "+z+" "+altro.f);
  }
  public static void main(String... args){ Main m=new Main(); m.altro=new Main(); m.go(); 
    long s=0; for(int i=0;i<3000000;i++){
      s+=g(i);
    }
    System.out.println(s);
    Integer nul=null; int q=nul;
  }
  static int g(int x){ return x%7; }
}`},[],['over','eval:v[1]=5','eval:tot=7','eval:z=2','eval:altro.f = 40+2','eval:K=1','eval:this.f','continue','over','continue'],{debug:{bps:{'Main.java':[5,12]},first:false}});
for(const p of r.pauses)console.log(line(p)); show(r);
r=await J({'src/app/Main.java':`package app;
import app.util.Tool;
import java.nio.file.*; import java.io.*; import java.util.*;
class Main {
  void main() throws Exception {
    System.out.println(Tool.raddoppia(4));
    Files.writeString(Path.of("out.txt"),"àè\\nb"); System.out.println(Files.readAllLines(Path.of("out.txt")));
    try(PrintWriter w=new PrintWriter(new FileWriter("log.txt",true))){ w.println("x"); }
    System.out.println(new Scanner(new File("dati.txt")).nextLine());
    try{ new Scanner(new File("boh.txt")); }catch(FileNotFoundException e){ System.out.println(e); }
    new File("dati.txt").delete();
    Thread t=new Thread(()->{ for(int i=0;i<3;i++){ System.out.println("t"+i); try{Thread.sleep(20);}catch(InterruptedException e){} } });
    t.start(); System.out.println("dopo"); t.join(); System.out.println("fine");
    new Thread(()->{ throw new RuntimeException("nel thread"); }).start();
    Thread.sleep(30);
    System.exit(3);
  }
}`,'src/app/util/Tool.java':'package app.util; public class Tool { public static int raddoppia(int x){ return x*2; } }','src/app/dati.txt':'prima\nseconda'},[],[],{dir:'src/app',file:'Main.java'});
show(r); try{console.log(JSON.stringify(r.read('src/app/out.txt')),r.read('src/app/log.txt'))}catch(e){console.log(String(e))} try{r.read('src/app/dati.txt');console.log('NON cancellato')}catch(e){console.log('cancellato')}
show(await J({'A.java':'public class A {\n  public static void main(String[] a){\n    int x = "ciao";\n    y++;\n  }\n}'},[]));
show(await J({'A.java':'public class A {\n  int f;\n}'},[]));
show(await J({'A.java':'import javax.swing.*;\npublic class A { public static void main(String[] a){ new JFrame(); } }'},[]));
show(await J({'A.java':'public class A { public static void main(String[] a){ java.util.List<String> l=new java.util.ArrayList<>(); l.get(3); } }'},[]));

show(await J({'A.java':'public class A { public static void main(String[] a){ try{"abc".charAt(9);}catch(Exception e){e.printStackTrace();} try{"abc".substring(2,9);}catch(Exception e){System.out.println(e);} try{Integer.parseInt("x1");}catch(Exception e){System.out.println(e);} try{ java.util.List.of(1).add(2);}catch(Exception e){System.out.println(e);} try{ new java.util.ArrayList<Integer>().iterator().next();}catch(Exception e){System.out.println(e);} try { Object o=null; o.toString(); } finally { System.out.println("fin"); } } }'},[]));
process.exit()
