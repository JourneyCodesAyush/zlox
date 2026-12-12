# Lox language reference

zlox implements the Lox language from [Crafting Interpreters](https://craftinginterpreters.com) by Robert Nystrom. This page summarizes the language as zlox runs it and lists where zlox differs from the book. For the full description of the language, see the book's [The Lox Language](https://craftinginterpreters.com/the-lox-language.html) chapter.

## Contents

- [Lox language reference](#lox-language-reference)
  - [Contents](#contents)
  - [Values and types](#values-and-types)
  - [Expressions](#expressions)
  - [Statements](#statements)
  - [Variables and scope](#variables-and-scope)
  - [Functions and closures](#functions-and-closures)
  - [Classes](#classes)
  - [Native functions](#native-functions)
  - [Grammar](#grammar)
  - [Limits](#limits)
  - [Errors](#errors)
  - [Differences from the book](#differences-from-the-book)

## Values and types

Lox has five kinds of values:

| Type    | Examples                      | Notes                                           |
| ------- | ----------------------------- | ----------------------------------------------- |
| Number  | `1`, `3.14`                   | Double-precision floating point.                |
| String  | `"hello"`                     | Double-quoted, may span lines. No escape codes. |
| Boolean | `true`, `false`               |                                                 |
| Nil     | `nil`                         | The absence of a value.                         |
| Object  | functions, classes, instances | Heap-allocated and garbage collected.           |

`false` and `nil` are falsey. Every other value is truthy, including `0` and the empty string.

Strings are interned, so two strings with the same characters are the same object and compare equal. Equality between values of different types is always false.

## Expressions

Operators from highest to lowest precedence:

| Operators         | Description                   | Associativity |
| ----------------- | ----------------------------- | ------------- |
| `.` `()`          | Property access and calls     | Left          |
| `!` `-`           | Logical not, negation (unary) | Right         |
| `*` `/`           | Multiplication, division      | Left          |
| `+` `-`           | Addition, subtraction         | Left          |
| `<` `<=` `>` `>=` | Comparison                    | Left          |
| `==` `!=`         | Equality                      | Left          |
| `and`             | Logical and (short-circuits)  | Left          |
| `or`              | Logical or (short-circuits)   | Left          |
| `=`               | Assignment                    | Right         |

`+` adds two numbers or concatenates two strings. All other arithmetic and comparison operators require numbers. `and` and `or` return one of their operands rather than a boolean.

## Statements

```lox
print "hello";          // print statement
1 + 2;                  // expression statement (result is discarded)

{                       // block, opens a new scope
  var a = 1;
}

if (a > 1) print "big"; else print "small";

while (a < 10) a = a + 1;

for (var i = 0; i < 3; i = i + 1) print i;
```

Every expression statement and `print` statement ends with a semicolon. A bare expression without a semicolon is a syntax error, so zlox does not print the value of a bare expression.

## Variables and scope

```lox
var a = 1;      // initialized
var b;          // initialized to nil
a = 2;          // assignment
```

- Variables declared at the top level are global. Globals may be redefined, and referring to a global that was never defined is a runtime error.
- Variables declared inside a block or function are local and scoped to that block.
- A local cannot be declared twice in the same scope, and cannot be read in its own initializer.
- A `for` loop's initializer variable is scoped to the loop.

## Functions and closures

```lox
fun add(a, b) {
  return a + b;
}

fun makeCounter() {
  var count = 0;
  fun increment() {
    count = count + 1;
    return count;
  }
  return increment;
}
```

- A function without a `return` statement returns `nil`.
- `return` is an error at the top level.
- Functions are first-class values and can be stored, passed and returned.
- A function captures the variables it refers to from enclosing scopes. A captured variable stays alive after its scope exits, and closures that capture the same variable share it.

## Classes

```lox
class Animal {
  init(name) {
    this.name = name;
  }

  speak() {
    print this.name;
  }
}

class Dog < Animal {
  speak() {
    super.speak();
    print "Woof!";
  }
}

var dog = Dog("Buddy");
dog.speak();
dog.age = 3;
```

- Calling a class creates an instance. If the class has an `init` method, it runs with the call's arguments, and the call returns the new instance.
- A class with no `init` takes no arguments.
- Fields are created by assignment. Reading a field that was never set is a runtime error.
- Methods are looked up on the class when no field of that name exists. A field with the same name as a method shadows it.
- `this` refers to the instance inside a method. It stays bound when a method is stored in a variable.
- `init` always returns the instance, and `return` with a value inside `init` is an error. A bare `return;` is allowed.
- `class B < A` makes B inherit all of A's methods. A class cannot inherit from itself, and the superclass must be a class.
- `super.name` refers to a method on the superclass, bound to the current instance.

## Native functions

| Function  | Description                                      |
| --------- | ------------------------------------------------ |
| `clock()` | Returns the elapsed processor time, as a number. |

## Grammar

```
program        -> declaration* EOF ;

declaration    -> classDecl | funDecl | varDecl | statement ;

classDecl      -> "class" IDENTIFIER ( "<" IDENTIFIER )? "{" function* "}" ;
funDecl        -> "fun" function ;
varDecl        -> "var" IDENTIFIER ( "=" expression )? ";" ;

statement      -> exprStmt | forStmt | ifStmt | printStmt
                | returnStmt | whileStmt | block ;

exprStmt       -> expression ";" ;
forStmt        -> "for" "(" ( varDecl | exprStmt | ";" )
                  expression? ";" expression? ")" statement ;
ifStmt         -> "if" "(" expression ")" statement ( "else" statement )? ;
printStmt      -> "print" expression ";" ;
returnStmt     -> "return" expression? ";" ;
whileStmt      -> "while" "(" expression ")" statement ;
block          -> "{" declaration* "}" ;

expression     -> assignment ;
assignment     -> ( call "." )? IDENTIFIER "=" assignment | logic_or ;
logic_or       -> logic_and ( "or" logic_and )* ;
logic_and      -> equality ( "and" equality )* ;
equality       -> comparison ( ( "!=" | "==" ) comparison )* ;
comparison     -> term ( ( ">" | ">=" | "<" | "<=" ) term )* ;
term           -> factor ( ( "-" | "+" ) factor )* ;
factor         -> unary ( ( "/" | "*" ) unary )* ;
unary          -> ( "!" | "-" ) unary | call ;
call           -> primary ( "(" arguments? ")" | "." IDENTIFIER )* ;
primary        -> "true" | "false" | "nil" | "this"
                | NUMBER | STRING | IDENTIFIER | "(" expression ")"
                | "super" "." IDENTIFIER ;

function       -> IDENTIFIER "(" parameters? ")" block ;
parameters     -> IDENTIFIER ( "," IDENTIFIER )* ;
arguments      -> expression ( "," expression )* ;

NUMBER         -> DIGIT+ ( "." DIGIT+ )? ;
STRING         -> "\"" <any char except "\"">* "\"" ;
IDENTIFIER     -> ALPHA ( ALPHA | DIGIT )* ;
ALPHA          -> "a" ... "z" | "A" ... "Z" | "_" ;
DIGIT          -> "0" ... "9" ;
```

Line comments start with `//` and run to the end of the line.

## Limits

| Limit                                      | Value     |
| ------------------------------------------ | --------- |
| Parameters or arguments per call           | 255       |
| Local variables per function               | 256       |
| Upvalues (captured variables) per function | 256       |
| Constants per function                     | 256       |
| Call depth                                 | 64 frames |

Exceeding a compile-time limit is a compile error. Exceeding the call depth is a runtime error ("Stack overflow.").

## Errors

zlox reports two kinds of errors and exits with a different status for each.

**Compile errors** are reported to standard error as `[line N] Error at 'token': message`, and the program does not run. The compiler recovers at the next statement boundary, so one run can report several errors. Exit status is 65.

**Runtime errors** are reported to standard error as a message followed by a stack trace, one `[line N] in function` entry per active call. Exit status is 70.

Messages you may see:

| Kind    | Message                                           |
| ------- | ------------------------------------------------- |
| Compile | Expect expression.                                |
| Compile | Invalid assignment target.                        |
| Compile | Already a variable with this name in this scope.  |
| Compile | Can't read local variable in its own initializer. |
| Compile | Can't return from top-level code.                 |
| Compile | Can't return a value from an initializer.         |
| Compile | Can't use 'this' outside of a class.              |
| Compile | Can't use 'super' outside of a class.             |
| Compile | Can't use 'super' in a class with no superclass.  |
| Compile | A class can't inherit from itself.                |
| Runtime | Undefined variable 'name'.                        |
| Runtime | Operands must be numbers.                         |
| Runtime | Operands must be two numbers or two strings.      |
| Runtime | Can only call functions and classes.              |
| Runtime | Expected N arguments but got M.                   |
| Runtime | Only instances have properties.                   |
| Runtime | Only instances have fields.                       |
| Runtime | Only instances have methods.                      |
| Runtime | Undefined property 'name'.                        |
| Runtime | Superclass must be a class.                       |
| Runtime | Stack overflow.                                   |

## Differences from the book

- A class prints as `<class Name>`, where the book prints `Name`.
- An instance prints as `<instance Name>`, where the book prints `Name instance`.
- Functions and bound methods print as `<fn name>`, and the top-level script prints as `<script>`.
- Method calls compile to a direct invoke instruction that skips creating a bound method. This changes performance only, not behavior.
- NaN boxing is not used. Values are a tagged struct.
