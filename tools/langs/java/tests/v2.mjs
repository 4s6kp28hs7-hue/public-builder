import {run,show,line} from '../../test.mjs';
const J=(f,a,c,o={})=>run({lang:'java',file:Object.keys(f)[0],args:[],debug:null,...o},f,'',a,c);
show(await J({'Main.java':`import java.util.*; import java.io.*;
public class Main {
  public static void main(String[] args) throws Exception{
    Scanner s=new Scanner(System.in); System.out.print("Nome? "); String n=s.nextLine(); System.out.print("Eta? "); int e=s.nextInt(); s.nextLine(); System.out.print("alt: "); double d=s.nextDouble(); System.out.println(n+e+d);
    System.out.println(new StringJoiner(", ","[","]").add("a").add("b"));
    try{ s.nextInt(); }catch(InputMismatchException x){System.out.println(x);} s.nextLine();
    BufferedReader r=new BufferedReader(new InputStreamReader(System.in)); System.out.print("riga: "); System.out.println(r.readLine()+"!");
    System.out.println(s.hasNextInt()); 
    try(Scanner q=new Scanner("a,b;c").useDelimiter("[,;]")){while(q.hasNext())System.out.print(q.next()+"|");}
    System.out.println();
    throw new IllegalStateException("fuori", new RuntimeException("causa"));
  }
}`},['Tommaso','18','1,75 ciao','abc']));
process.exit()
