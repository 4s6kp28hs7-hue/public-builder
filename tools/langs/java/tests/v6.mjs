import {run,show,line} from '../../test.mjs';
const J=(f,a,c,o={})=>run({lang:'java',file:Object.keys(f)[0],args:[],debug:null,...o},f,o.dir||'',a,c);
const T=async(n,b,o)=>{console.log('--',n);const r=await J({'A.java':'import java.util.*;import java.util.function.*;import java.util.stream.*;import java.io.*;import java.time.*;import java.math.*;\n'+b},o?.a||['5'],o?.c||[],o||{});for(const p of r.pauses)console.log(line(p));show(r);};
await T('deadlock','public class A { public static void main(String[] a) throws Exception { Object x=new Object(); synchronized(x){ x.wait(); } } }');
await T('exit in try','public class A { public static void main(String[] a){ try { System.out.println("a"); System.exit(0); } catch(Throwable t){ System.out.println("NO"); } finally { System.out.println("NO"); } } }');
await T('oop',`interface Forma { double area(); default String nome(){ return getClass().getSimpleName(); } }
abstract class Base implements Forma, Comparable<Forma> { public int compareTo(Forma o){ return Double.compare(area(), o.area()); } @Override public String toString(){ return String.format("%s %.2f", nome(), area()); } }
class Cerchio extends Base { double r; Cerchio(double r){ this.r=r; } public double area(){ return Math.PI*r*r; } }
class Quad extends Base { double l; Quad(double l){ super(); this.l=l; } public double area(){ return l*l; } }
sealed interface S permits X, Y {} record X(int a) implements S {} record Y(String b, X x) implements S {}
public class A { 
  class Interna { int v=campo; } int campo=9;
  static <T extends Comparable<T>> T max(List<T> l){ T m=l.get(0); for(T t:l) if(t.compareTo(m)>0) m=t; return m; }
  static String d(S s){ return switch(s){ case X(int q) when q>3 -> "grande"+q; case X x -> "X"; case Y(var b, X(var k)) -> b+k; }; }
  static int conta(int... v){ return v.length; }
  enum Op implements IntBinaryOperator { PIU("+"){ public int applyAsInt(int a,int b){return a+b;} }, PER("*"){ public int applyAsInt(int a,int b){return a*b;} }; final String s; Op(String s){this.s=s;} }
  public static void main(String[] a){ 
  List<Base> l=new ArrayList<>(List.of(new Cerchio(1),new Quad(2),new Cerchio(.5))); Collections.sort(l); System.out.println(l); System.out.println(d(new X(5))+d(new X(1))+d(new Y("b",new X(2)))+conta(1,2,3));
  System.out.println(new A().new Interna().v); for(Op o:Op.values()) System.out.print(o+o.s+o.applyAsInt(3,4)+" "); System.out.println(Op.valueOf("PIU").ordinal());
  System.out.println(IntStream.rangeClosed(1,5).mapToObj(i->"n"+i).collect(Collectors.joining(",")));
  Map<Boolean,List<Integer>> p=Stream.of(1,2,3,4,5,6).collect(Collectors.partitioningBy(x->x%2==0)); System.out.println(p);
  System.out.println(Stream.of("aa","b","cc").collect(Collectors.groupingBy(String::length,Collectors.counting())));
  int[][] m={{1,2},{3,4}}; for(int[] r:m){ for(int x:r) System.out.printf("%3d",x); System.out.println(); } System.out.println(Arrays.deepToString(m)+Arrays.stream(m[1]).sum());
  String t="""
    ciao
      mondo""";
  System.out.println(t); Object o=3.5; if(o instanceof Double q && q>3) System.out.println("dbl "+q); 
  long big=1L<<40; int ov=Integer.MAX_VALUE+1; System.out.println(big+" "+ov+" "+(char)('a'+1)+" "+(int)'z'+" "+5/2+" "+-7%3+" "+7>>>1);
  } }`.replace(' "+7>>>1',' "+(7>>>1)'));
await T('varie',`public class A { static int k; static class Ris implements AutoCloseable { public void close(){ System.out.println("chiuso"); } }
  static class MiaEcc extends Exception { MiaEcc(String m){ super(m); } }
  static int f() throws MiaEcc { try { k++; throw new MiaEcc("mia"); } finally { k+=10; } }
  public static void main(String[] a) throws Exception { try(Ris r=new Ris()){ System.out.println("dentro"); } try { f(); } catch(MiaEcc e){ System.out.println(e.getMessage()+k+e.getStackTrace()[0].getLineNumber()); }
  BigInteger b=BigInteger.ONE; for(int i=1;i<=30;i++) b=b.multiply(BigInteger.valueOf(i)); System.out.println(b); System.out.println(new BigDecimal("0.1").add(new BigDecimal("0.2")));
  System.out.println(LocalDate.of(2024,2,28).plusDays(2)+" "+Duration.ofMinutes(90)); Random r=new Random(42); System.out.println(r.nextInt(100)+" "+r.nextInt(100));
  LinkedList<Integer> ll=new LinkedList<>(List.of(1,2,3)); ll.removeFirst(); ll.addFirst(9); Deque<Integer> st=new ArrayDeque<>(); st.push(1); st.push(2); System.out.println(ll+" "+st.pop()+" "+new PriorityQueue<>(List.of(3,1,2)).poll());
  Iterator<Integer> it=ll.iterator(); try{ for(Integer x:ll) ll.remove(x); }catch(ConcurrentModificationException e){ System.out.println("CME"); }
  StringBuilder sb=new StringBuilder("abc"); sb.insert(1,"X").reverse().setCharAt(0,'Z'); System.out.println(sb+" "+"a,b,,c".split(",").length+" "+"Ciao".chars().sum()+" "+String.join("-",List.of("x","y"))+" "+"abc".compareTo("abd")+" "+"  s ".strip()+"|"+"x".repeat(3)+" "+"Hello".matches("H.*o"));
  System.out.println(Integer.toBinaryString(10)+Integer.toHexString(255)+Integer.parseInt("ff",16)+" "+Double.compare(1,2)+" "+Math.round(2.5)+" "+Math.floorMod(-3,5)+" "+0.1f+" "+1e10+" "+100.0/3+" "+(float)1/3+" "+Long.MAX_VALUE+" "+Double.MAX_VALUE);
  System.out.println(String.format("%05d|%-6s|%6.2f|%x|%,d|%e|%b|%c|%%",42,"ab",3.14159,255,1234567,12345.678,true,'c'));
  Optional<String> op=Optional.of("v"); op.map(String::toUpperCase).ifPresent(System.out::println); Function<Integer,Function<Integer,Integer>> add=x->y->x+y; System.out.println(add.apply(3).apply(4)); int[] c=new int[3]; Arrays.fill(c,7); int[] d=c.clone(); d[0]=1; System.out.println(Arrays.toString(c)+Arrays.equals(c,d)+Arrays.hashCode(c)); 
  etichetta: for(int i=0;i<3;i++) for(int j=0;j<3;j++){ if(j==1) continue etichetta; if(i==2) break etichetta; System.out.print(i+""+j+" "); } System.out.println(); System.out.println(new int[0].getClass().getSimpleName()+" "+"s".hashCode()+" "+Objects.hash(1,2)+" "+Character.getNumericValue('7')+Character.isLetter('é'));
  Integer i1=127,i2=127,i3=1000,i4=1000; System.out.println((i1==i2)+" "+(i3==i4)+" "+i3.equals(i4)); assert 1>2 : "no"; int z=1; z+=2.7; System.out.println(z+" "+(byte)200+" "+(5&3|8^2)+" "+(~5)); System.out.print("fine senza a capo"); } }`);
await T('conc',`import java.util.concurrent.*; import java.util.concurrent.locks.*; import java.util.concurrent.atomic.*;
public class A { static int n; public static void main(String[] a) throws Exception { ExecutorService ex=Executors.newFixedThreadPool(2); List<Future<Integer>> f=new ArrayList<>(); for(int i=0;i<4;i++){ int k=i; f.add(ex.submit(()->{ Thread.sleep(5); return k*k; })); } for(Future<Integer> x:f) System.out.print(x.get()+" "); ex.submit(()->System.out.println(Thread.currentThread().getName())); ex.shutdown(); System.out.println(ex.awaitTermination(1,TimeUnit.SECONDS));
 System.out.println(CompletableFuture.supplyAsync(()->20).thenApply(x->x+1).thenCombine(CompletableFuture.supplyAsync(()->2),(x,y)->x*y).get());
 Lock l=new ReentrantLock(); Condition c=l.newCondition(); boolean[] ok={false}; Thread t=new Thread(()->{ l.lock(); try{ while(!ok[0]) c.await(); System.out.println("svegliato"); }catch(InterruptedException e){} finally{ l.unlock(); } }); t.start(); Thread.sleep(5); l.lock(); ok[0]=true; c.signalAll(); l.unlock(); t.join();
 CountDownLatch cd=new CountDownLatch(3); for(int i=0;i<3;i++) new Thread(()->{ synchronized(A.class){ n++; } cd.countDown(); }).start(); cd.await(); System.out.println(n+" "+Thread.currentThread().getName());
 BlockingQueue<String> q=new LinkedBlockingQueue<>(); new Thread(()->{ try{ q.put("da coda"); }catch(InterruptedException e){} }).start(); System.out.println(q.take()); char[] cc={'c','h'}; System.out.println(cc); Random r=new Random(42); System.out.println(r.nextInt(100)+" "+r.nextInt(100)+" "+r.nextDouble()+" "+r.nextGaussian()+" "+r.nextInt(5,10));
 ScheduledExecutorService s=Executors.newScheduledThreadPool(1); s.scheduleAtFixedRate(()->System.out.print("tic "),0,10,TimeUnit.MILLISECONDS); Thread.sleep(35); s.shutdown(); System.out.println("fine"); } }`);
await T('debug thread',`public class A { 
 public static void main(String[] a) throws Exception {
  Thread t=new Thread(()->{
    int k=1;
    k++; System.out.println(k);
  });
  t.start();
  t.join();
  System.out.println("x"); } }`,{debug:{bps:{'A.java':[5]},first:false},c:['over','over','over','continue']});
process.exit()
