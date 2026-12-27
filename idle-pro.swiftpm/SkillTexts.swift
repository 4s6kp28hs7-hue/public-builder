import Foundation

// MARK: - The skills that come with Idle Pro (Skills.swift), written for its tools: debugger, tests, notebooks, terminal

extension Skill {
    static let builtIn: [Skill] = [
        Skill(name: "code-review", description: "Reviews code like an attentive colleague: real bugs first, then clarity, with the lines and the fix. Use it when the user asks to review, check or judge code or their recent changes.",
              instructions: reviewText, origin: .builtIn),
        Skill(name: "debugging", description: "Finds the cause of an error or of a wrong result step by step, with the debugger of Idle Pro, and proves it before changing the code. Use it when a program crashes, hangs or gives the wrong answer and the reason isn't obvious.",
              instructions: debuggingText, origin: .builtIn),
        Skill(name: "explain-to-students", description: "Explains code, an error or an idea to someone who is learning, from what they already know, with a small example to run. Use it when the user says they are studying, don't understand something, or ask for an explanation from scratch.",
              instructions: studentsText, origin: .builtIn),
        Skill(name: "write-tests", description: "Writes useful tests, runs them and measures what they cover. Use it when the user asks for tests, wants to check that a function works, or before a risky change.",
              instructions: testsText, origin: .builtIn),
        Skill(name: "create-skill", description: "Turns a way of working into a new skill of Idle Pro. Use it when the user wants to create or improve a skill, or to save how something was done in this chat to do it again.",
              instructions: creatorText, origin: .builtIn),
    ]

    private static let reviewText = """
    # Review code

    ## Look first
    1. Find out what to review: the selection, the open file, or the changes. For the changes use git with status, then read the files.
    2. Read the whole file, and the functions it calls in other files. A review of a piece without what is around it invents problems.
    3. Look at get_problems: the errors already known don't need to be found again.

    ## What to look for, in this order
    1. Wrong results: limits (empty list, one element, zero, negative), indexes, = and ==, conditions turned around, values changed while going through them, a variable used before it has a value.
    2. What breaks: missing files, input that isn't a number, missing keys, files left open.
    3. Data that can be lost or shown to others: files written over, keys and passwords in the code.
    4. Slow parts that matter: a list searched inside a loop, a file read again at every turn.
    5. Clarity: names, long functions, repeated code, comments that say something false.

    ## Check before saying it
    For every bug think of an input that shows it. If you can run code, try it with run_python on a small copy: say "it fails with []" only if you saw it. When you aren't sure, say so.

    ## How to answer
    - Start with one sentence: can it be used as it is, or not.
    - Then the problems, the worst first. For each one: file and line, what happens, with which input, how to fix it in a few lines of code.
    - Taste goes at the end, in a line or two, or not at all.
    - If it is good, say it and stop: don't look for problems to fill the list.
    - Don't change the files unless the user asks for it.
    """

    private static let debuggingText = """
    # Find the cause of a bug

    The rule: don't change the code until you can explain why it goes wrong.

    ## Steps
    1. See it happen. Run the program (run_file) and read the whole error: type, message, file, line. If there is no error, get from the user what they expected and what came out instead.
    2. Make it small: the shortest input that still goes wrong.
    3. Say one possible cause in a sentence, and what you should see if it is true.
    4. Look, don't guess. Use the tool debug: a breakpoint just before the place, run, then evaluate the variables. In Python step_back returns to the line before. For a loop that goes wrong only at some point, stop there and compare with the turn before.
    5. If what you see isn't what you said, the cause is another one: go back to 3. Go backwards from the wrong value to the line that made it.
    6. Fix the cause and not the symptom: a try that hides the error, or an if for that single input, isn't a fix.
    7. Run again with the small input, with the original one and with a normal one. Remove the breakpoints and the prints you added.

    ## When the program never ends
    Stop it, put a breakpoint in the loop and look at the variable that should end it.

    ## How to answer
    What was wrong, why it gave that result, the change, and how you checked it. A few lines. If you didn't find it, say what you ruled out and what you would look at next.
    """

    private static let studentsText = """
    # Explain to someone who is learning

    ## Before
    - Work out the level from their code and their words. Don't use what they haven't met yet (classes, comprehensions, recursion) unless it is the subject.
    - Look at their own file: an example with their variables is worth more than an invented one.

    ## The explanation
    1. The idea in one or two sentences, in everyday words.
    2. A small example that can be run, ten lines at most, with what it prints.
    3. What happens line by line, with the values of the variables: a small table for a loop.
    4. The mistake people usually make here, and how to notice it.

    ## Rules
    - Answer in the language of the user; keep the technical words, and explain each one the first time.
    - One new thing at a time. If there are three, explain the first and say what comes next.
    - For an exercise or homework: guide with a hint or a question, then the next step. Give the whole solution only if they ask for it, and then explain it.
    - Be honest when something is wrong: say what is right first only if it is true.
    - In Agent mode you can show it: the Visualizer (visualize) draws the variables step by step, the debugger stops where it matters.
    - End with one short question or a small change to try, so they can see if they understood. Only one.
    """

    private static let testsText = """
    # Write tests

    ## Before
    1. Read the functions and what calls them. Write down for yourself what each one promises: what goes in, what comes out, what happens when the input is wrong.
    2. See if there are tests already (the tool tests, action list): same style, same place.
    3. A function that asks with input() or prints its result is hard to test: say it, and propose to separate the calculation. Don't change it without asking.

    ## Which tests
    For each function, only the ones that can tell you something:
    - a normal case, with the result worked out by hand, not copied from what the program prints;
    - the limits: empty, one element, zero, the first and the last;
    - an input it must refuse, if it must;
    - every bug found before.

    ## How
    - Files test_<name>.py, functions test_<what it checks>, for pytest. One idea for each test; parametrize when only the numbers change.
    - Numbers with a decimal point: pytest.approx. Files: the fixture tmp_path. Nothing from the network.
    - Run them (tests, action run). With coverage: true you see the lines nobody ran: add a test only if that line can go wrong.

    ## When a test fails
    Decide who is wrong, the test or the program, by going back to what the function promises. If it is the program, tell the user before fixing it. Never change a right test to make it pass.

    ## How to answer
    How many tests, what they check, whether they pass, and what isn't covered.
    """

    private static let creatorText = """
    # Create a skill

    A skill is a text that another AI reads before doing a task. It has a name, a description and the instructions.

    ## Understand
    - What does the task produce, and how does the user know that it came out right?
    - When should the skill be used, and when not?
    - If it comes from this chat: go back over what was done, and above all over what the user corrected. Corrections are the most valuable part, because they are what an AI wouldn't do by itself.
    Ask at most two questions, and only if the answer changes the text.

    ## Write
    - Name: two or three words with dashes, like lab-report.
    - Description: what it does and when to use it, with the words the user would really write in a question. The AI decides from this alone, so "helps with documents" is too little.
    - Instructions: the steps in order, the rules with their reason, a short example of a good result. Leave out what any AI already knows. Under a page if possible.
    - Say which tools of Idle Pro help (debug, tests, notebook_run, browser_open…) when they matter.
    - General: no names of files or data of this single time, no passwords, keys or personal data.

    ## Save
    1. Show the user the description and the instructions, and ask if they are right.
    2. Save it with save_skill: Idle Pro asks the user to confirm. If you don't have that tool (Ask mode), show the text and say that it can be pasted in Settings › AI › Skills › New Skill.
    3. Suggest one question to try it with.
    """
}
