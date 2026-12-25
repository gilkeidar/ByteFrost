// ByteFrost Shell (Boot Sector)
// Shell needs 2 pages (512 bytes) of RAM for data

.start 0x2000

// Note on types:
// 1. All types are stored as little-endian.
// 2. char = unsigned char = uint8_t
// 3. int = int16_t 
// 4. We are using the following struct definitions:
// typedef struct {
// 		char name[MAX_COMMAND_NAME_LENGTH + 1];
//		void (*handler)();
// } command_t; --> sizeof(command_t) = 8 bytes

// Memory Layout
// 0xFFFF	+----------------------------------+
// ...		| MMIO (8 KB / 32 pages)           |
// 0xE000   +----------------------------------+
// 0xDFFF   | Stack (4 KB / 16 pages)          |
// ...      |                                  |
// 0xD000   +----------------------------------+
// 0xCFFF   | User Space (41.5 KB / 166 pages) |
// ...      |                                  |
// 0x2A00   |                                  |
// 0x29FF   +----------------------------------+
// ...      | Shell Data (512 bytes / 2 pages) |
// ...      | (argv)                           |
// 0x2980   | char *argv[] (128 bytes)         |
// 0x297F   | (command_buf)                    |
// ...      | (command_buf)                    |
// 0x2900   | char command_buf[] (128 bytes)   |
// 0x28FF   | (Reserved)                       |
// ...      | (Reserved)                       |
// 0x28F9   | Reserved Space (7 bytes)         |
// 0x28F8   | int8_t argc (1 byte)             |
// 0x28F7   | (commands)                       |
// ...      | (commands)                       |
// 0x2800   | command_t commands[] (248 bytes) |
// 0x27FF   +----------------------------------+
// ...      | Boot Sector (2 KB / 16 pages)    |
// 0x2000   | (shell code goes here)           |
// 0x1FFF   +----------------------------------+
// ...      | ROM (8 KB / 32 pages)            |
// 0x0000   +----------------------------------+

// Stack Calling Convention
// 1. Caller (before callee runs)
//	  1. Push caller-saved registers (R0 - R3)
//		 * NOTE: ARs are NOT saved. The SP and BP are always for the current
//               function's stack frame, the PC points at the next instruction,
//               and the DP is overridable; the caller should assume its value
//               is not preserved after a call to a function.
//       * NOTE: In fact, the DP is used to store the address of the return
//               value, so that the DP is always overwritten (for functions that
//               return void, DP is set to NULL)
//    2. Push callee arguments (last in the order first)
//       * Example: For a function call f(3, 4, 5), first 5 will be pushed, then
//                  4, then 3. This allows for more intuitive argument offsets
//                  from the BP since the positive argument offset for 3 (the
//                  first argument) will be smaller than the positive argument
//                  offset for 4 (the second argument).
//    3. Push return address and jump to callee.
//       * Either using CALL :label or JSR (with DP set to the callee address)
// 2. Callee (Prolog)
//    * The caller's return address is now at the top of the stack.
//    1. Push the current BP (save the caller's base pointer)
//    2. Set the BP to the SP (defines the callee's base pointer)
//    3. Make space for local variables by decrementing the SP by the total size
//       of the callee's local variable in bytes
// 3. Callee (Epilog)
//    1. (Return Value) Set the DP to the address of the return value, or NULL
//       if the function has no return value (returns void).
//    2. Free the stack frame by setting the SP to the BP.
//    3. Pop the caller's BP from the stack (i.e., set the BP to
//       {*(SP + 1), *SP} (little endian))
//    4. Pop the return address and return to the caller.
//       * Using RTS
// 4. Caller (after callee returns)
//    1. Pop the callee arguments from the stack.
//    2. Restore the caller-saved registers (R0 - R3)
//    3. (Return Value) Use return value whose address is in DP.
//       * NOTE: The return value may be stored in the callee's stack frame,
//               which has been reclaimed. Hence, the first thing that the
//               caller must do is to create a local copy of the return value in
//               its stack frame, and note that to do this safely the return
//               value must be stored in already-allocated space. Hence, the
//               return value must be effectively treated as a local variable;
//               the compiler (or the assembly programmer) must calculate the
//               size of the return value as part of the local variable space on
//               the stack - though on second thought perhaps this isn't
//               necessary, since to use the return value the caller must
//               immediately assign it to a variable (or potentially a temporary
//               variable if the return value is used in some expression, so it
//               is the same either way); if so, then it's safe to not make a
//               copy of the return value so long as no stack space needs to be
//               allocated to assign the return value to a variable (which is
//               already allocated - if a local variable then in the caller's
//               stack frame).
// UPDATE: scrap this - can instead have the caller start by allocating space on
// the stack for the return value and it will return a hidden argument to the
// callee (last in the list so first to pop) with the pointer to this memory.
// the callee then can just *ret_memory_in_caller = return value. No need to
// overwrite DP - it should be part of the saved registers!
// So:
// 1. PUSH R0, R1, R2, and R3
// 2. MAG R0, %DP, H
// 3. PUSH R0
// 4. MAG R0, %DP, L
// 5. PUSH R0

// New calling convention:
// 1. Caller (before callee runs)
//    1. If the callee has a return value:
//		 1. Allocate space on the stack for the return value type.
//	  2. Push caller-saved registers (R0 - R3, DP)
//		 * NOTE: Other ARs are NOT saved. The SP and BP are always for the
//               current function's stack frame, and the PC points at the next
//               instruction.
//    3. Push callee arguments (last in the order first)
//       1. If the callee has a return value:
//          1. Push the pointer to the return value memory as the first (and
//             therefore the last "hidden" argument after the user-defined args)
//             argument.
//       * Example: For a function call f(3, 4, 5), first 5 will be pushed, then
//                  4, then 3. This allows for more intuitive argument offsets
//                  from the BP since the positive argument offset for 3 (the
//                  first argument) will be smaller than the positive argument
//                  offset for 4 (the second argument).
//    4. Push return address and jump to callee.
//       * Either using CALL :label or JSR (with DP set to the callee address)
// 2. Callee (Prolog)
//    * The caller's return address is now at the top of the stack.
//    1. Push the current BP (save the caller's base pointer)
//    2. Set the BP to the SP (defines the callee's base pointer)
//    3. Make space for local variables by decrementing the SP by the total size
//       of the callee's local variable in bytes
// 3. Callee (Epilog)
//    1. If the callee has a return value:
//       1. Write the return value to *ret_val (the hidden last pointer argument
//          that points at the caller's reserved memory for storing the return
//          value of the callee)
//    2. Free the stack frame by setting the SP to the BP.
//    3. Pop the caller's BP from the stack (i.e., set the BP to
//       {*(SP + 1), *SP} (little endian))
//    4. Pop the return address and return to the caller.
//       * Using RTS
// 4. Caller (after callee returns)
//    1. Pop the callee arguments from the stack (user args).
//    2. If the callee has a return value:
//       1. Pop the hidden return value reserve memory pointer argument.
//    3. Restore the caller-saved registers (R0 - R3, DP)
//    4. If the callee has a return value:
//       1. Can read the return value that's stored in the caller's stack frame
//          (at *SP).
//       2. Need to use the return value (or not do anything) at this point,
//          like storing it in a variable (or in a temp variable if the return
//          value is used as part of an expression) which was already allocated
//          as part of the local variable component of the stack in the caller's
//          prolog.
//       3. Free the return value memory by incrementing SP by the return value
//          type's size.

// MMIO Addresses
.define 2 keyboard_address		0xF400

// Type Macro Definitions
.define 2 NULL					0x0000

// Configuration Constants
.define 2 STACK_TOP				0xDFFF
.define 4 STACK_TOP_MAGIC		0x5A5A5A5A

// Shell-specific Constants
.define	1 MAX_COMMAND_LEN		127
.define 1 MAX_COMMAND_NAME_LEN	5
.define 1 sizeof_command_t		8
.define 1 struct_command_t_handler_offset	6 // MAX_COMMAND_NAME_LEN + 1
.define 1 NUM_COMMANDS			31		// not 32 so that argc fits in same page
.define 1 PROMPT				0x5d 	// ']'
.define 1 DELIMITER_1			0x20	// ' '

// Note: this may conflict with 0x09 being intercepted as just '9' by the
// display driver - actually it won't be cause 0x00 - 0x10 is only intercepted
// on the Tx path (ByteFrost --> UART / display), not on the Rx path
// (UART --> ByteFrost)
.define	1 DELIMITER_2			0x09	// '\t' (need to check that this works)

// Variable Addresses (in shell data pages)
.define 2 commands				0x2800
.define 2 argc					0x28F8
.define	2 command_buf			0x2900
.define	2 argv					0x2980

// void __start(void) 
// @brief The entry point of the ByteFrost shell program.
// This function sets up the stack in order to call main() using the ByteFrost
// calling convention.
// @c_source
// void __start(void)
// {
//		/* set up stack */
//		%SP = STACK_TOP;
//		push(STACK_TOP_MAGIC);
//		%BP = %SP;
//
//		/* local variables */
//		int ret;
//
//		ret = main();
//		printf("SHELL $?: %d\n", ret);
//		halt();
// }
.define 1 __start_ARGS			 0

.define 1 __start_LOCALS		-2
.define 1 __start_LOCAL_ret		-2
:__start
//OUT '\n'
//OUT '_'
//OUT '_'
//OUT 's'
//OUT 't'
//OUT 'a'
//OUT 'r'
//OUT 't'
//OUT '\n'
//	1.	Set up stack
//		1.	SP = top of stack
LDA %SP, H, STACK_TOP[1]
LDA %SP, L, STACK_TOP[0]

//	2.	Push stack top magic number sequence (in little-endian fashion)
//	  	NOTE: Since the stack pointer is not pointing at any data, first "push"
// 			  is just a regular store.
LDR R0, STACK_TOP_MAGIC[3]
SDW R0, %SP, #0
LDR R0, STACK_TOP_MAGIC[2]
PUSH R0
LDR R0, STACK_TOP_MAGIC[1]
PUSH R0
LDR R0, STACK_TOP_MAGIC[0]
PUSH R0
//	3.	Set BP to point at top-of-stack magic number sequence
//		(first two bytes act as "saved bp" of the "caller" of __start)
MAA %BP, %SP, #0
//	4.	Allocate space  for local variables
MAA %SP, %SP, __start_LOCALS
//	5.	int ret = main(); (no arguments)
//		*	Use ret as return value (push &ret as ret_val arg).
//		1.	Push caller-saved registers (not needed; for demonstration)
PUSH R0
PUSH R1
PUSH R2
PUSH R3
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//		3.	Push callee arguments (needed for return value pointer)
MAA, %DP, %BP, __start_LOCAL_ret
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//		4.	Call main([int *ret_val])
//OUT 'C'
//OUT 'A'
//OUT 'L'
//OUT 'L'
//OUT ' '
//OUT ':'
//OUT 'm'
//OUT 'a'
//OUT 'i'
//OUT 'n'
//OUT '\n'
CALL :main
//		5.	Pop callee args (needed for return value)
POP R0
POP R0
//		6.	Restore caller-saved registers
POP R0
MGA %DP, L, R0
POP R0
MGA %DP, H, R0
POP R3
POP R2
POP R1
POP R0
//		7.	DON'T free return value of main() (used as local variable)
//	6.	Print shell return value
//		printf("SHELL $?: %d", ret)
POP R0	//	R0 = ret low
POP R1	//	R1 = ret high

OUT 'S'
OUT 'H'
OUT 'E'
OUT 'L'
OUT 'L'
OUT ' '
OUT '$'
OUT '?'
OUT ':'
OUT ' '
OUT '0'
OUT 'x'
OUT R1, I
OUT R0, I

//	7.	Break
BRK

// int main(void)
// @brief shell command handling loop
// @regs (which caller-saved registers are used):
// @stack (local variables)
// char (uint8_t) input_char - [bp - 2] - stores current input character
// uint8_t length 			 - [bp - 3] - stores current command length
// @ret shell's exit status code (0 on success, non-zero on error)
// @c_source
// int main(void)
// {
//		char input_char;		/* stored in R0 */
//		uint8_t length = 0;		/* stored in R1 */
//		char *next_char = &command_buf[0];
//		int ret = 0;
//
//		/* initialize commands struct (needed since assembler can't write data
//		 * directly to binary yet */
//		init_commands();
//
//		/* to avoid pushing caller-saved registers in init_commands() call,
//		 * initialize local variables here */
//
//		printf("\n%c ", PROMPT);
//		for (;;) {
//			/* get input character from keyboard (stdin at some point?) */
//			input_char = getchar();	/* getchar() implemented inline */
//
//			if (input_char == '\r') {
//				/* terminate current command string and handle command */
//				*next_char = '\0'; /* command_buf[length] = '\0'; */
//				handle_command();  /* should eventually return status code */
//
//				/* empty buffer */
//				length = 0;
//				next_char = &commands_buf[0];
//				printf("%c ", PROMPT);
//			} else if (length < MAX_COMMAND_LENGTH) {
//				/* there's room to add an additional character to the command
//				 * string buffer */
//				/* command_buf[length] = input_char; */
//				*next_char = input_char;
//				length++;
//				next_char++;
//			}
//		}
//
//		/* currently unreachable */
//		return ret;
// }
//
.define 1 main_ARGS					 2		
.define 1 main_ARG_ret_val			 4
.define 1 main_ARG_ret_val_hi		 5

.define	1 main_LOCALS				-4
.define 1 main_LOCAL_next_char		-2
.define 1 main_LOCAL_next_char_hi	-1
.define 1 main_LOCAL_ret			-4
.define 1 main_LOCAL_ret_hi			-3
:main
//OUT 'm'
//OUT 'a'
//OUT 'i'
//OUT 'n'
//OUT '\n'
//CALL :shell_print_cmd
//	prolog (assumes caller's return address is at the top of the stack)
//		1. Push caller's BP to the stack (little-endian)
//			1. R0 = BP[H], Push R0
MAG R0, %BP, H
PUSH R0
//			2. R0 = BP[L], Push R0
MAG R0, %BP, L
PUSH R0
//		2. BP = SP
MAA %BP, %SP, #0
//		3. Make space for local variables
MAA %SP, %SP, main_LOCALS

//	function body
//	R0 = input_char, R1 = length, R2 and R3 as temporary storage
//	0.	Variables
//		1.	char (uint8_t) input_char; --> in R0
//		2.	uint8_t length = 0; (uint8_t is sufficient as MAX_COMMAND_LENGTH
//								 is <= 255) --> in R1
//		3.	char *next_char = &command_buf[0];
//		4.	int ret = 0;
//	1.	init_commands();
//		1.	Push caller-saved registers (none)
//		2.	Push callee arguments (none)
//		3.	Call init_commands()
CALL :shell_init_commands
//		4.	Pop callee arguments (none)
//		5.	Pop caller-saved registers (none)
//	2.	Variable initialization
//		1.	length = 0; (R1 = 0)
LDR R1, #0
//		2.	next_char = &command_buf[0] = command_buf;
LDR R2, command_buf[0]
SDW R2, %BP, main_LOCAL_next_char
LDR R2, command_buf[1]
SDW R2, %BP, main_LOCAL_next_char_hi
//		3.	ret = 0
LDR R2, #0
SDW R2, %BP, main_LOCAL_ret
SDW R2, %BP, main_LOCAL_ret_hi
//	2.	printf("\n%s ", PROMPT);
OUT '\n'
OUT PROMPT, A
OUT ' '
//	3.	for (;;) {
:main_loop
//		1.	input_char = getchar();
//			*	Get input character from keyboard (stdin at some point?)
//			1.	DP = keyboard MMIO address (next character)
LDA %DP, L, keyboard_address[0]
LDA %DP, H, keyboard_address[1]
:main_loop_getchar
//			*	Needs to poll (valid character is non-zero)	
//				1.	input_char = R0 = *DP
LDW R0, %DP, #0
//				2.	If input_char == 0, no character seen yet; keep polling
TST R0, #0
BEQ :main_loop_getchar
OUT R0, A
//		2.	if (input_char == '\r') {
//			*	If input character is Carriage return
//			*	Evaluate condition
//			1.	If input_char != '\r', goto else if condition
TST R0, '\r'
BNE :main_loop_else_if
//			*	**NOTE:** only \r was printed, need to print Line Feed as well
//				to ensure that the cursor is properly placed. Not sure why this
//				is needed since Unix just uses LF character... Oh it's a minicom
//				issue, minicom enter sends 0x0D (\r) instead of 0x0A (\n in
//				ASCII)
OUT #0xA, A
//			1.	*next_char = '\0';
//				*	Terminate current command string
//				1.	DP = next_char
LDW R2, %BP, main_LOCAL_next_char
MGA %DP, L, R2
LDW R2, %BP, main_LOCAL_next_char_hi
MGA %DP, H, R2
//				2.	*DP = '\0'
LDR R2, '\0'
SDW R2, %DP, #0
//			2.	handle_command();
//				1.	Push caller-saved registers (R0 and R1)
PUSH R0
PUSH R1
//				2.	Push callee arguments (none)
//				3.	Call handle_command()
//CALL :shell_print_cmd
CALL :shell_handle_command
//				4.	Pop callee arguments (none)
//				5.	Pop caller-saved registers (R0 and R1)
POP R1
POP R0
//			3.	length = 0;
//				*	Empty buffer
LDR R1, #0
//			4.	next_char = &command_buf[0] = command_buf
//				*	Empty buffer
LDR R2, command_buf[0]
SDW R2, %BP, main_LOCAL_next_char
LDR R2, command_buf[1]
SDW R2, %BP, main_LOCAL_next_char_hi
//			5.	printf("%s ", PROMPT);
OUT PROMPT, A
OUT ' '
JMP :main_loop_after_else
//		3.	} else if (length < MAX_COMMAND_LENGTH) {
:main_loop_else_if
//			*	There's room to add an additional character to the current
//				command string in the buffer
//			*	Evaluate condition
//				1.	If length >= MAX_COMMAND_LENGTH goto else
//					1.	If length - MAX_COMMAND_LENGTH >= 0 goto else
LDR R2, MAX_COMMAND_LEN
TST R1, R2
BPL :main_loop_else
//			1.	*next_char = input_char
//				1.	DP = next_char
LDW R2, %BP, main_LOCAL_next_char
MGA %DP, L, R2
LDW R2, %BP, main_LOCAL_next_char_hi
MGA %DP, H, R2
//				2.	*DP = input_char = R0
SDW R0, %DP, #0
//			2.	length++
INC R1
//			3.	next_char++
//				1.	DP++
MAA %DP, %DP, #1
//				2.	next_char = DP
MAG R2, %DP, L
SDW R2, %BP, main_LOCAL_next_char
MAG R2, %DP, H
SDW R2, %BP, main_LOCAL_next_char_hi
//		4.	}
JMP :main_loop_after_else
:main_loop_else // empty (no else statement)
:main_loop_after_else
//	4.	}
JMP :main_loop

//	NOTE: epilog currently unreachable. Need a command that explicitly jumps to
//	the epilog's label

//	epilog
:main_epilog
//		1.	Write return value
//			1.	DP = ret_val
//				1.	R0 = *(BP + ret_val offset) = ret_val lo
LDW R0, %BP, main_ARG_ret_val
//				2.	DP[L] = R0 = ret_val lo
MGA %DP, L, R0
//				3.	R0 = *(BP + ret_val hi offset) = ret_val hi
LDW R0, %BP, main_ARG_ret_val_hi
//				4.	DP[H] = R0 = ret_val hi
MGA %DP, H, R0
//			2.	*DP = ret
//				1.	R0 = *(BP + ret offset) = ret lo
LDW R0, %BP, main_LOCAL_ret
//				2. *DP = ret lo
SDW R0, %DP, #0
//				3.	R0 = *(BP + ret offset hi) = ret hi
LDW R0, %BP, main_LOCAL_ret_hi
//				4. *(DP + 1) = ret hi
SDW R0, %DP, #1
//		2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//		3.	Pop BP from stack
//			1.	BP = {*(SP + 1), *SP}
//				1.	R0 = *SP, SP++
POP R0
//				2.	BP[L] = R0
MGA %BP, L, R0
//				3.	R0 = *SP, SP++
POP R0
//				4.	BP[H]
MGA %BP, H, R0
//		4.	Return (RTS)
RTS

// Shell helper functions (shell_*)

// void init_commands(void)
// @brief initialize commands array
// @regs (which caller-saved registers are used):
// @stack (local variables)
// @c_source
// void init_commands()
// {
//		/* doing this in code since ByteFrost assembler can't set data directly
//		 */
//		memset(commands, 0, sizeof(commands));
//		
//		/* command 0: echo EXPR */
//		snprintf(commands[0].name, sizeof(commands[0].name), "echo");
//		commands[0].handler = echo_handler;
// }
:shell_init_commands
//OUT 's'
//OUT 'h'
//OUT 'e'
//OUT 'l'
//OUT 'l'
//OUT '_'
//OUT 'i'
//OUT 'n'
//OUT 'i'
//OUT 't'
//OUT '_'
//OUT 'c'
//OUT 'o'
//OUT 'm'
//OUT 'm'
//OUT 'a'
//OUT 'n'
//OUT 'd'
//OUT 's'
//OUT '\n'
//	prolog
//	1.	Push caller's BP to the stack
//		*	NOTE: possible optimization - for a function that doesn't make use
//			of the BP at all, can remove pushing and setting the BP and the
//			corresponding pop from the function's prolog and epilog to save 10
//			instructions!
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables (not needed)

//	function body
//	1.	memset(commands, 0, sizeof(commands));
//		1.	DP = &commands
LDA %DP, L, commands[0]
LDA %DP, H, commands[1]
//		2.	R0 = 31 commands * sizeof(command_t) = 31 * 8 = 248
//			*	NOTE: Easiest to just hardcode this, though technically that
//				mean that changing the NUM_COMMANDS macro does nothing by
//				itself
LDR R0, #248	//	31 commands * sizeof(command_t) = 31 * 8 = 248
LDR R1, #0		//	0 to write to *DP in loop
//		3.	while (R0 > 0) {
:shell_init_commands_memset_loop
//			*	Evaluate loop condition
//			*	If R0 <= 0, go to end of loop
TST R0, #0
BEQ :shell_init_commands_memset_loop_end
//			1.	*DP = 0
SDW R1, %DP, #0
//			2.	DP++
MAA %DP, %DP, #1
//			3.	R0--
DEC R0
//		4.	}
JMP :shell_init_commands_memset_loop
:shell_init_commands_memset_loop_end
//	2.	Reset DP to equal &commands
LDA %DP, L, commands[0]
LDA %DP, H, commands[1]
//	3.	Set up command "echo"
//		1.	snprintf(commands[0].name, sizeof(commands[0].name), "echo")
//			1.	DP = &(commands[0].name) = &(commands[0]) (already points there)
//			2.	*DP = "echo"
LDR R0, 'e'
SDW R0, %DP, #0
LDR R0, 'c'
SDW R0, %DP, #1
LDR R0, 'h'
SDW R0, %DP, #2
LDR R0, 'o'
SDW R0, %DP, #3
LDR R0, '\0'
SDW R0, %DP, #4
//		2.	commands[0].handler = echo_handler;
//			1.	DP = &(commands[0].handler)
MAA %DP, %DP, struct_command_t_handler_offset
//			2.	*DP = echo_handler
LDR R0, :handle_echo[0]
SDW R0, %DP, #0
LDR R0, :handle_echo[1]
SDW R0, %DP, #1

//	4.	Set up new command
MAA %DP, %DP, #2	// Skip to commands[1]

//	TODO: Add more command handlers here...

//	epilog
//	1.	Write return value (void) - do nothing
//	2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	3.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	4.	Return (RTS)
RTS

// void handle_command(void)
// @c_source
// void handle_command(void)
// {
//		command_t *command;
//
//		/* in-place split command_buf and set argc and argv */
//		split_string();
//
//		if (argc == 0) {
//			/* no command provided */
//			return;
//		}
//
//		command = get_handler(argv[0]);
//
//		if (command == NULL) {
//			printf("%s: command not found\n", argv[0]);
//		} else {
//			command->handler();
//		}
// }
.define 1 shell_handle_command_ARGS				 0

.define 1 shell_handle_command_LOCALS			-2
.define 1 shell_handle_command_LOCAL_command	-2
.define 1 shell_handle_command_LOCAL_command_hi	-1
:shell_handle_command
//	prolog
//	1.	Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables
MAA %SP, %SP, shell_handle_command_LOCALS

//	function body
//	1.	split_string();
//		1.	Push caller-saved registers (none)
//		2.	Push callee arguments (none)
//		3.	Call split_string();
CALL :shell_split_string
//CALL :shell_print_cmd
//		4.	Pop callee arguments (none)
//		5.	Pop saved registers (none)
//	2.	if (argc == 0) return
LDA %DP, L, argc[0]
LDA %DP, H, argc[1]
LDW R0, %DP, #0
TST R0, #0
BEQ :shell_handle_command_epilog
//	3.	command = get_handler(argv[0]);
//		*	Use command as return value (push &command as ret_val arg).
//		1.	Push caller-saved registers (none)
//		2.	Push callee arguments.
//			1.	&command (return value)
MAA %DP, %BP, shell_handle_command_LOCAL_command
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//			2.	argv[0] = *argv
//				1.	DP = argv
LDA %DP, L, argv[0]
LDA %DP, H, argv[1]
//				2.	R0 = *(DP + 1) --> argv[0] high; PUSH R0
LDW R0, %DP, #1
PUSH R0
//				3.	R0 = *DP --> argv[0] low; PUSH R0 
LDW R0, %DP, #0
PUSH R0
//		3.	Call get_handler()
CALL :shell_get_handler
//		4.	Pop callee arguments
MAA %SP, %SP, shell_get_handler_ARGS
//		5.	Pop saved registers (none)
//	4.	if (command == NULL) {
//		*	Evaluate condition
//			1.	If command != NULL, goto else
LDW R0, %BP, shell_handle_command_LOCAL_command
TST R0, NULL[0]
BNE :shell_handle_command_else
LDW R0, %BP, shell_handle_command_LOCAL_command_hi
TST R0, NULL[1]
BNE :shell_handle_command_else
//		1.	printf("%s: command not found\n", argv[0]);
//			1.	DP = argv
LDA %DP, L, argv[0]
LDA %DP, H, argv[1]
//			2.	{R1, R0} = *DP = *argv = argv[0]
LDW R0, %DP, #0
LDW R1, %DP, #1
//			3.	DP = argv[0]
MGA %DP, L, R0
MGA %DP, H, R1
//			4.	R0 = *DP = argv[0][0]
LDW R0, %DP, #0
//			5.	while (R0 != '\0') {
:shell_handle_command_print_string_loop
//				*	Evaluate condition
//					1.	If R0 == '\0', goto end of loop
TST R0, '\0'
BEQ :shell_handle_command_print_string_loop_end
//				1.	Print R0
OUT R0, A
//				2.	DP++
MAA %DP, %DP, #1
//				3.	R0 = *DP
LDW R0, %DP, #0
JMP :shell_handle_command_print_string_loop
//			6.	}
:shell_handle_command_print_string_loop_end
//			7.	Print ": command not found\n"
OUT ':'
OUT ' '
OUT 'c'
OUT 'o'
OUT 'm'
OUT 'm'
OUT 'a'
OUT 'n'
OUT 'd'
OUT ' '
OUT 'n'
OUT 'o'
OUT 't'
OUT ' '
OUT 'f'
OUT 'o'
OUT 'u'
OUT 'n'
OUT 'd'
OUT '\n'
JMP :shell_handle_command_after_else
//	5.	} else {
:shell_handle_command_else
//		1.	command->handler();
//			1.	DP = command
LDW R0, %BP, shell_handle_command_LOCAL_command
MGA %DP, L, R0
LDW R0, %BP, shell_handle_command_LOCAL_command_hi
MGA %DP, H, R0
//			2.	DP += handler offset = &(command->handler)
MAA %DP, %DP, struct_command_t_handler_offset
//			3.	DP = *DP = command->handler
LDW R0, %DP, #0
LDW R1, %DP, #1
MGA %DP, L, R0
MGA %DP, H, R1
//			4.	Push caller-saved registers (none)
//			5.	Push callee arguments (none)
//			6.	JSR (function pointer dereference!)
JSR
//			7.	Pop callee arguments (none)
//			8.	Pop caller-saved registers (none)
//		}
:shell_handle_command_after_else

//	epilog
:shell_handle_command_epilog
//	1.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	2.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	3.	Return (RTS)
RTS

// void split_string(void)
// @c_source
// void split_string(void)
// {
//		char *s = command_buf;
//		uint8_t found_token = 0;	/* boolean in R0 */
//		char **argv_next = argv;
//
//		argc = 0;
//		while (*s != '\0') {
//			if (*s == DELIMITER1 || *s == DELIMITER2) {
//				found_token = 0;
//				*s = '\0';
//			} else if (!found_token) {
//				found_token = 1;
//				*argv_next = s;
//				argv_next++;	/* i.e., argv_next += sizeof(char *) --> + 2
//				argc++;
//			}
//			s++;
//		}
// }
.define 1 shell_split_string_LOCALS				-4
.define 1 shell_split_string_LOCAL_s			-2
.define 1 shell_split_string_LOCAL_s_hi			-1
.define 1 shell_split_string_LOCAL_argv_next	-4
.define 1 shell_split_string_LOCAL_argv_next_hi	-3
:shell_split_string
//OUT 's'
//OUT 'h'
//OUT 'e'
//OUT 'l'
//OUT 'l'
//OUT '_'
//OUT 's'
//OUT 'p'
//OUT 'l'
//OUT 'i'
//OUT 't'
//OUT '_'
//OUT 's'
//OUT 't'
//OUT 'r'
//OUT 'i'
//OUT 'n'
//OUT 'g'
//OUT '\n'
//	prolog
//	1.	Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables
MAA %SP, %SP, shell_split_string_LOCALS

//	function body
//	* R0 = found_token, R1 = argc, R2 is temp storage, R3 = *s or temp storage
//	1.	Variable Initialization
//		1.	char *s = command_buf 
LDR R2, command_buf[0]
SDW R2, %BP, shell_split_string_LOCAL_s
LDR R2, command_buf[1]
SDW R2, %BP, shell_split_string_LOCAL_s_hi
//		2.	uint8_t found_token = 0 (R0)
LDR R0, #0
//		3.	char **argv_next = argv
LDR R2, argv[0]
SDW R2, %BP, shell_split_string_LOCAL_argv_next
LDR R2, argv[1]
SDW R2, %BP, shell_split_string_LOCAL_argv_next_hi
//	2.	argc = 0 (R1 = argc = 0)
LDR R1, #0
//		1.	DP = &argc
LDA %DP, L, argc[0]
LDA %DP, H, argc[1]
//		2.	*DP = R1 = 0
SDW R1, %DP, #0
//	3.	while (*s != '\0') {
:shell_split_string_loop
//		*	Evaluate loop condition
//			1.	DP = s
LDW R2, %BP, shell_split_string_LOCAL_s
MGA %DP, L, R2
LDW R2, %BP, shell_split_string_LOCAL_s_hi
MGA %DP, H, R2
//			2.	R3 = *DP = *s
LDW R3, %DP, #0
//			3.	if (*s == '\0') goto loop exit
TST R3, '\0'
BEQ :shell_split_string_loop_end
//		1.	if (*s == DELIMITER1 || *s == DELIMITER2) {
//			1.	if (*s == DELIMITER1) goto if body
LDR R2, DELIMITER_1
TST R3, R2
BEQ :shell_split_string_if_body
//			2.	if (*s != DELIMITER2) goto else if condition
LDR R2, DELIMITER_2
TST R3, R2
BNE :shell_split_string_else_if_cond
:shell_split_string_if_body
//			3.	found_token = 0; (R0 = 0)
LDR R0, #0
//			4.	*s = '\0'
//				1.	DP = s
LDW R2, %BP, shell_split_string_LOCAL_s
MGA %DP, L, R2
LDW R2, %BP, shell_split_string_LOCAL_s_hi
MGA %DP, H, R2
//				2.	R2 = '\0'; *DP = R2
LDR R2, '\0'
SDW R2, %DP, #0
//			5.	Jump to end of if-else chain
JMP :shell_split_string_if_else_chain_end
//		2.	} else if (!found_token) {
:shell_split_string_else_if_cond
//			*	if (found_token (R0) != 0) goto end of if-else chain
TST R0, #0
BNE :shell_split_string_if_else_chain_end
//			2.	found_token = 1 (R0 = 1)
LDR R0, #1
//			3.	*argv_next = s;
//				1.	DP = argv_next
LDW R2, %BP, shell_split_string_LOCAL_argv_next
MGA %DP, L, R2
LDW R2, %BP, shell_split_string_LOCAL_argv_next_hi
MGA %DP, H, R2
//				2.	R2 = s (low), *DP = R2
LDW R2, %BP, shell_split_string_LOCAL_s
SDW R2, %DP, #0
//				3.	R2 = s (high), *DP = R2
LDW R2, %BP, shell_split_string_LOCAL_s_hi
SDW R2, %DP, #1
//			4.	argv_next += 2 (point to next argv slot)
//				1.	DP += 2
MAA %DP, %DP, #2
//				2.	R2 = DP[L], *(BP + argv_next lo offset) = R2
MAG R2, %DP, L
SDW R2, %BP, shell_split_string_LOCAL_argv_next
//				3.	R2 = DP[H], *(BP + argv_next hi offset) = R2
MAG R2, %DP, H
SDW R2, %BP, shell_split_string_LOCAL_argv_next_hi
//			5.	argc++
//				1.	argc++ (R1++)
INC R1
//				1.	DP = &argc
LDA %DP, L, argc[0]
LDA %DP, H, argc[1]
//				2.	*DP = R1 (argc)
SDW R1, %DP, #0
//			}
:shell_split_string_if_else_chain_end
//		3.	s++
//			1.	DP = s
LDW R2, %BP, shell_split_string_LOCAL_s
MGA %DP, L, R2
LDW R2, %BP, shell_split_string_LOCAL_s_hi
MGA %DP, H, R2
//			2.	DP++
MAA %DP, %DP, #1
//			3.	R2 = DP[L], *(BP + s lo offset) = R2
MAG R2, %DP, L
SDW R2, %BP, shell_split_string_LOCAL_s
//			4.	R2 = DP[H], *(BP + s hi offset) = R2
MAG R2, %DP, H
SDW R2, %BP, shell_split_string_LOCAL_s_hi
//		3.	Jump to start of loop
JMP :shell_split_string_loop
:shell_split_string_loop_end

//	epilog
//	1.	Return value (void) - do nothing
//	2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	3.	Pop BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	4.	Return (RTS)
RTS

// command_t *get_handler(char *command_name)
// @pre command_name must not be NULL and must point at a null-terminated C
//      string (typically argv[0]).
// @c_source
// command_t *get_handler(char *command_name)
// {
//		uint8_t i;	/* in R0 */
//		int tmp;	/* for strcmp() return value */
//		command_t *handler = NULL;
//		command_t *cur_command = &commands[0];
//
//		for (i = 0; i < NUM_COMMANDS; i++) {
//			if ((tmp = strcmp(command_name, cur_command->name)) == 0) {
//				/* found matching command */
//				handler = cur_command;
//				break;
//			}
//			cur_command++;	/* cur_command += sizeof(command_t) = 8
//		}
//
//		return handler;
// }
.define 1 shell_get_handler_ARGS					 4
.define 1 shell_get_handler_ARG_command_name		 4
.define 1 shell_get_handler_ARG_command_name_hi		 5
.define 1 shell_get_handler_ARG_ret_val				 6
.define 1 shell_get_handler_ARG_ret_val_hi			 7

.define 1 shell_get_handler_LOCALS					-6
.define 1 shell_get_handler_LOCAL_tmp				-2
.define 1 shell_get_handler_LOCAL_tmp_hi			-1
.define 1 shell_get_handler_LOCAL_handler			-4
.define 1 shell_get_handler_LOCAL_handler_hi		-3
.define 1 shell_get_handler_LOCAL_cur_command		-6
.define 1 shell_get_handler_LOCAL_cur_command_hi	-5
:shell_get_handler
//OUT 's'
//OUT 'h'
//OUT 'e'
//OUT 'l'
//OUT 'l'
//OUT '_'
//OUT 'g'
//OUT 'e'
//OUT 't'
//OUT '_'
//OUT 'h'
//OUT 'a'
//OUT 'n'
//OUT 'd'
//OUT 'l'
//OUT 'e'
//OUT 'r'
//OUT '\n'
//	prolog
//	1.	Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables
MAA %SP, %SP, shell_get_handler_LOCALS

//	function body
//	R0 = i, R1 - R3 temporary storage
//	1.	Variable Initialization
//		1.	i = 0 --> R0 = 0
LDR R0, #0
//		2.	handler = NULL
//			1.	R1 = NULL
LDR R1, NULL[0]
//			2.	*(BP + handler offset lo) = R1 = NULL
SDW R1, %BP, shell_get_handler_LOCAL_handler
//			3.	*(BP + handler offset hi) = R1 = NULL
LDR R1, NULL[1]
SDW R1, %BP, shell_get_handler_LOCAL_handler_hi
//		3.	cur_command = &commands[0] = commands
LDR R1, commands[0]
SDW R1, %BP, shell_get_handler_LOCAL_cur_command
LDR R1, commands[1]
SDW R1, %BP, shell_get_handler_LOCAL_cur_command_hi
//	2.	for (; i < NUM_COMMANDS; i++) {
:shell_get_handler_loop
//		*	Test loop condition
//			1.	if (i >= NUM_COMMANDS) goto epilog
LDR R1, NUM_COMMANDS
//				*	if (i - NUM_COMMANDS >= 0) goto epilog
TST R0, R1
BPL :shell_get_handler_epilog
//		1.	tmp = strcmp(command_name, &(cur_command->name))
//			*	Use tmp as return value (push &tmp as ret_val arg).
//				1.	Push caller-saved registers (R0)
PUSH R0
//				2.	Push callee arguments.
//					1.	&tmp (return value)
MAA %DP, %BP, shell_get_handler_LOCAL_tmp
MAG R1, %DP, H
PUSH R1
MAG R1, %DP, L
PUSH R1
//					2.	&(cur_command->name)
LDW R1, %BP, shell_get_handler_LOCAL_cur_command_hi
PUSH R1
LDW R1, %BP, shell_get_handler_LOCAL_cur_command
PUSH R1
//					3.	command_name
LDW R1, %BP, shell_get_handler_ARG_command_name_hi
PUSH R1
LDW R1, %BP, shell_get_handler_ARG_command_name
PUSH R1
//				3.	Call string_strcmp()
CALL :string_strcmp
//				4.	Pop callee arguments
MAA %SP, %SP, string_strcmp_ARGS
//				5.	Pop saved registers (R0)
POP R0
//		2.	if (tmp != 0) skip if body
LDW R1, %BP, shell_get_handler_LOCAL_tmp
TST R1, #0
BNE :shell_get_handler_loop_after_if
LDW R1, %BP, shell_get_handler_LOCAL_tmp_hi
TST R1, #0
BNE :shell_get_handler_loop_after_if
//		3.	handler = &commands[i] = cur_command;
LDW R1, %BP, shell_get_handler_LOCAL_cur_command
SDW R1, %BP, shell_get_handler_LOCAL_handler
LDW R1, %BP, shell_get_handler_LOCAL_cur_command_hi
SDW R1, %BP, shell_get_handler_LOCAL_handler_hi
//		4.	break (goto epilog)
JMP :shell_get_handler_epilog
:shell_get_handler_loop_after_if
//		5. (Loop update)
//			1.	i++ (R0++)
INC R0
//			2.	cur_command += sizeof(command_t)
LDW R1, %BP, shell_get_handler_LOCAL_cur_command
MGA %DP, L, R1
LDW R1, %BP, shell_get_handler_LOCAL_cur_command_hi
MGA %DP, H, R1
MAA %DP, %DP, sizeof_command_t
MAG R1, %DP, L
SDW R1, %BP, shell_get_handler_LOCAL_cur_command
MAG R1, %DP, H
SDW R1, %BP, shell_get_handler_LOCAL_cur_command_hi
//		6.	Goto start of loop
JMP :shell_get_handler_loop

//	epilog
:shell_get_handler_epilog
//	1.	Write return value
//		1.	DP = ret_val
LDW R0, %BP, shell_get_handler_ARG_ret_val
MGA %DP, L, R0
LDW R0, %BP, shell_get_handler_ARG_ret_val_hi
MGA %DP, H, R0
//		2.	*DP = handler --> *ret_val = handler
LDW R0, %BP, shell_get_handler_LOCAL_handler
SDW R0, %DP, #0
LDW R0, %BP, shell_get_handler_LOCAL_handler_hi
SDW R0, %DP, #1
//	2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	3.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	4.	Return (RTS)
RTS

// Command handlers (handle_*)

// void echo_handler(void)
// @brief echo - display a line of text
// @c_source
// void echo_handler()
// {
//		uint8_t i = 1;	/* stored in R0 */
//		char ** argv_next = &argv[1];
//
//		for (; i < argc; i++) {
//			printf("%s", *argv_next);
//			if (i < argc - 1) {
//				printf(" ");
//			}
//			argv_next++;	/* += sizeof(char *) --> += 2 */
//		}
//		printf("\n");
//	}
.define 1 handle_echo_ARGS					 0

.define 1 handle_echo_LOCALS				-2
.define 1 handle_echo_LOCAL_argv_next		-2
.define 1 handle_echo_LOCAL_argv_next_hi	-1
:handle_echo
//	prolog
//	1.	Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables
MAA %SP, %SP, handle_echo_LOCALS

//	function body
//	R0 = i, R1 - R3 temporary storage
//	1.	Variable initialization
//		1.	i = 1 (R0 = 1)
LDR R0, #1
//		2.	argv_next = &argv[1] = argv + sizeof(char *) = argv + 2
//			1.	DP = argv
LDA %DP, L, argv[0]
LDA %DP, H, argv[1]
//			2.	DP += sizeof(char *) = argv + 2
MAA %DP, %DP, #2
//			3.  R1 = DP[L]; argv_next lo = R1
MAG R1, %DP, L
SDW R1, %BP, handle_echo_LOCAL_argv_next
//			4.	R1 = DP[H]; argv_next hi = R1
MAG R1, %DP, H
SDW R1, %BP, handle_echo_LOCAL_argv_next_hi
//	2.	for (; i < argc; i++) {
:handle_echo_loop
//		*	Evaluate the loop condition
//			1.	If i - argc >= 0, skip loop
//				1.	DP = &argc
LDA %DP, L, argc[0]
LDA %DP, H, argc[1]
//				2.	R1 = *DP = argc
LDW R1, %DP, #0
//				3.	If i (R0) - R1 (argc) >= 0, skip loop
TST R0, R1
BPL :handle_echo_loop_end
//		1.	printf("%s", *argv_next);
//			1.	DP = argv_next
LDW R1, %BP, handle_echo_LOCAL_argv_next
MGA %DP, L, R1
LDW R1, %BP, handle_echo_LOCAL_argv_next_hi
MGA %DP, H, R1
//			2.	DP = *argv_next
LDW R1, %DP, #0
LDW R2, %DP, #1
MGA %DP, L, R1
MGA %DP, H, R2
//			3.	print *argv_next until '\0' reached
//				1.	R1 = *DP = current character
LDW R1, %DP, #0
//				2.	while (R1 != '\0') {
:handle_echo_print_string_loop
//					*	Evaluate the loop condition
//						1.	If R1 == '\0', break out of loop
TST R1, '\0'
BEQ :handle_echo_print_string_loop_end
//					1.	Print R1
OUT R1, A
//					2.	DP++
MAA %DP, %DP, #1
//					3.	R1 = *DP
LDW R1, %DP, #0
//				}
JMP :handle_echo_print_string_loop
:handle_echo_print_string_loop_end
//		2.	if (i < argc - 1) {
//			*	Evaluate if condition
//				1.	If i - argc - 1 >= 0, skip if body
//					1.	DP = &argc
LDA %DP, L, argc[0]
LDA %DP, H, argc[1]
//					2.	R1 = *DP - 1 = argc - 1
LDW R1, %DP, #0
DEC R1
//					3.	If i (R0) - R1 (argc - 1) >= 0, skip if body
TST R0, R1
BPL :handle_echo_loop_after_if
//			1.	print ' '
OUT ' '
//			}
:handle_echo_loop_after_if
//		3.	argv_next++
//			1.	DP = argv_next
LDW R1, %BP, handle_echo_LOCAL_argv_next
MGA %DP, L, R1
LDW R1, %BP, handle_echo_LOCAL_argv_next_hi
MGA %DP, H, R1
//			2.	DP += 2 (sizeof char *)
MAA %DP, %DP, #2
//			3.	argv_next = DP
MAG R1, %DP, L
SDW R1, %BP, handle_echo_LOCAL_argv_next
MAG R1, %DP, H
SDW R1, %BP, handle_echo_LOCAL_argv_next_hi
//		4.	Loop update
//			1.	i++
INC R0
JMP :handle_echo_loop
//		}
:handle_echo_loop_end
//	3.	Print '\n'
OUT '\n'

//	epilog
//	1.	Write return value - none; do nothing
//	2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	3.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	4.	Return (RTS)
RTS

// Math Library (math_*)

// int uint8_to_int(uint8_t x [, int *ret_val])
// @brief Given a uint8_t x, this function returns an equivalent zero-extended
//        integer.
// @param[in] x: an unsigned byte (range: 0 - 255)
// @regs (which caller-saved registers are used): DP, R0
// @stack (local variables)
// name - [bp - offset] - explanation
// @ret a zero extended integer equivalent to x. (i.e., {0x00, x})
//
// @c_source
// int uint8_to_int(uint8_t x) {
// 		return (int)x;
// }
.define 1 math_uint8_to_int_ARG_x			4
.define	1 math_uint8_to_int_ARG_ret_val		5
.define	1 math_uint8_to_int_ARG_ret_val_hi	6
:math_uint8_to_int
//OUT 'm'
//OUT 'a'
//OUT 't'
//OUT 'h'
//OUT '_'
//OUT 'u'
//OUT 'i'
//OUT 'n'
//OUT 't'
//OUT '8'
//OUT '_'
//OUT 't'
//OUT 'o'
//OUT '_'
//OUT 'i'
//OUT 'n'
//OUT 't'
//OUT '\n'
//	prolog (assumes caller's return address is at the top of the stack)
//		1. Push caller's BP to the stack (little-endian)
//			1. R0 = BP[H], Push R0
MAG R0, %BP, H
PUSH R0
//			2. R0 = BP[L], Push R0
MAG R0, %BP, L
PUSH R0
//		2. BP = SP
MAA %BP, %SP, #0
//		3. Make space for local variables (not necessary)

//	function body (empty)

//	epilog
//		1.	*ret_val = {0x00, x}
//			1.	DP = ret_val
//				1.	R0 = *(BP + ret_val offset) = ret_val lo
LDW R0, %BP, math_uint8_to_int_ARG_ret_val
//				2.	DP[L] = R0 = ret_val lo
MGA %DP, L, R0
//				3.	R0 = *(BP + ret_val hi offset) = ret_val hi
LDW R0, %BP, math_uint8_to_int_ARG_ret_val_hi
//				4.	DP[H] = R0 = ret_val hi
MGA %DP, H, R0
//			2.	*DP = {0x00, x}
//				1.	R0 = *(BP + x offset) = x
LDW R0, %BP, math_uint8_to_int_ARG_x
//				2.	*DP = R0
SDW R0, %DP, #0
//				3.	R0 = 0
LDR R0, #0
//				4.	*(DP + 1) = 0x00
SDW R0, %DP, #1
//		2.	Free stack frame (SP = BP) (not necessary, SP didn't move)
//		3.	Pop BP from stack
//			1.	BP = {*(SP + 1), *SP}
//				1.	R0 = *SP, SP++
POP R0
//				2.	BP[L] = R0
MGA %BP, L, R0
//				3.	R0 = *SP, SP++
POP R0
//				4.	BP[H]
MGA %BP, H, R0
//		4.	Return (RTS)
RTS

// int sub_int(int x, int y [, int *ret_val])
// @brief Given integers x and y, compute their difference x - y.
// @param[in] x: an integer
// @param[in] y: another integer
// @regs (which caller-saved registers are used):
// @stack (local variables)
// name - [bp - offset] - explanation
// @ret an integer containing the quantity x - y.
//
// @c_source
// int sub_int(int x, int y) {
// 		return x - y;
// }
.define 1 math_sub_int_ARG_x			4
.define 1 math_sub_int_ARG_x_hi			5
.define 1 math_sub_int_ARG_y			6
.define 1 math_sub_int_ARG_y_hi			7
.define 1 math_sub_int_ARG_ret_val		8
.define 1 math_sub_int_ARG_ret_val_hi	9
:math_sub_int
//OUT 'm'
//OUT 'a'
//OUT 't'
//OUT 'h'
//OUT '_'
//OUT 's'
//OUT 'u'
//OUT 'b'
//OUT '_'
//OUT 'i'
//OUT 'n'
//OUT 't'
//OUT '\n'
//	prolog
//		1. Push caller's BP to the stack (little-endian)
//			1. R0 = BP[H], Push R0
MAG R0, %BP, H
PUSH R0
//			2. R0 = BP[L], Push R0
MAG R0, %BP, L
PUSH R0
//		2. BP = SP
MAA %BP, %SP, #0
//		3.	Make space for local variables (not necessary)

//	function body
//		1.	DP = ret_val
//			1.	R0 = *(BP + ret_val low offset)
LDW R0, %BP, math_sub_int_ARG_ret_val
//			2.	DP[L] = R0
MGA %DP, L, R0
//			3.	R0 = *(BP + ret_val hi offset)
LDW R0, %BP, math_sub_int_ARG_ret_val_hi
//			4.	DP[H] = R0
MGA %DP, H, R0
//		2.	R0 = x_low, R1 = y_low
//			1.	R0 = *(BP + x low offset)
LDW R0, %BP, math_sub_int_ARG_x
//			2.	R1 = *(BP + y low offset)
LDW R1, %BP, math_sub_int_ARG_y
//		3.	R0 = x_low - y_low (SUB)
SUB R0, R0, R1
//		4.	*DP = R0
SDW R0, %DP, #0 
//		5.	R0 = x_hi, R1 = y_hi
LDW R0, %BP, math_sub_int_ARG_x_hi
LDW R1, %BP, math_sub_int_ARG_y_hi
//		6.	R0 = x_hi - y_hi + carry (SBC)
SBC R0, R0, R1
//		7.	*(DP + 1) = R0
SDW R0, %DP, #1

//	epilog
//		2.	Free stack frame (SP = BP) (not necessary, SP didn't move)
//		3.	Pop BP from stack
//			1.	BP = {*(SP + 1), *SP}
//				1.	R0 = *SP
POP R0
//				2.	BP[L] = R0
MGA %BP, L, R0
//				3.	R0 = *(SP + 1)
POP R0
//				4.	BP[H]
MGA %BP, H, R0
//		4.	Return (RTS)
RTS

// int sub_uint8(uint8_t x, uint8_t y [, int *ret_val])
// @brief Given two unsigned bytes, this function returns their difference as an
//		  integer.
// @param[in] x: an unsigned byte (range: 0 - 255)
// @param[in] y: an unsigned byte (range: 0 - 255)
// @regs (which caller-saved registers are used): DP, R0
// @stack (local variables)
// name - [bp - offset] - explanation
// ret  - [bp - 2] - stores return value (before copied to caller)
// @ret x - y stored as an integer (which can store the full range of the
//		difference [-255, 255])
//
// @c_source
// int sub_uint8(uint8_t x, uint8_t y)
// {
// 		return sub_int(uint8_to_int(x), uint8_to_int(y));
// }
.define 1 math_sub_uint8_ARGS			 4	// size of args "struct"
.define 1 math_sub_uint8_ARG_x			 4
.define 1 math_sub_uint8_ARG_y			 5
.define 1 math_sub_uint8_ARG_ret_val	 6
.define 1 math_sub_uint8_ARG_ret_val_hi	 7

.define	1 math_sub_uint8_LOCALS			-6	// size of local variables "struct"
.define 1 math_sub_uint8_LOCAL_ret		-2
.define 1 math_sub_uint8_LOCAL_ret_hi	-1
.define 1 math_sub_uint8_LOCAL_tmp1		-4
.define 1 math_sub_uint8_LOCAL_tmp1_hi	-3
.define 1 math_sub_uint8_LOCAL_tmp2		-6
.define 1 math_sub_uint8_LOCAL_tmp2_hi	-5
:math_sub_uint8
//OUT 'm'
//OUT 'a'
//OUT 't'
//OUT 'h'
//OUT '_'
//OUT 's'
//OUT 'u'
//OUT 'b'
//OUT '_'
//OUT 'u'
//OUT 'i'
//OUT 'n'
//OUT 't'
//OUT '8'
//OUT '\n'
//	prolog
//		1. Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//		2. BP = SP
MAA %BP, %SP, #0
//		3. Make space for local variables
MAA %SP, %SP, math_sub_uint8_LOCALS

//	function body
//	1.	ret = sub_int(uint8_to_int(x), uint8_to_int(y));
//		1.	int tmp1 = uint8_to_int(x);
//			*	Use tmp1 as return value (push &tmp1 as ret_val arg).
//			1.	Push caller-saved registers (not needed).
//			2.	Push callee arguments
//				1.	&tmp1 (return value)
MAA %DP, %BP, math_sub_uint8_LOCAL_tmp1
MAG R0, %DP, H
PUSH R0,
MAG R0, %DP, L
PUSH R0
//				2.	x
MAA %DP, %BP, math_sub_uint8_ARG_x
LDW R0, %DP, #0
PUSH R0
//			3.	Call uint8_to_int()
CALL :math_uint8_to_int
//			4.	Pop callee arguments
MAA %SP, %SP, #3
//			5.	Pop saved registers (none)
//		2.	int tmp2 = uint8_to_int(y);
//			*	Use tmp2 as return value (push &tmp2 as ret_val arg).
//			1.	Push caller-saved registers (not needed).
//			2.	Push callee arguments.
//				1.	&tmp2 (return value)
MAA %DP, %BP, math_sub_uint8_LOCAL_tmp2
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//				2.	y
MAA %DP, %BP, math_sub_uint8_ARG_y
LDW R0, %DP, #0
PUSH R0
//			3.	Call uint8_to_int()
CALL :math_uint8_to_int
//			4.	Pop callee arguments
MAA %SP, %SP, #3
//			5.	Pop saved registers (none)
//		3.	ret = sub_int(tmp1, tmp2)
//			*	Use ret as return value (push &ret as ret_val arg).
//			1.	Push caller-saved registers (not needed).
//			2.	Push callee arguments.
//				1.	&ret (return value)
MAA %DP, %BP, math_sub_uint8_LOCAL_ret
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//				2.	tmp2
MAA %DP, %BP, math_sub_uint8_LOCAL_tmp2
LDW R0, %DP, #1
PUSH R0
LDW R0, %DP, #0
PUSH R0
//				3.	tmp1
MAA %DP, %BP, math_sub_uint8_LOCAL_tmp1
LDW R0, %DP, #1
PUSH R0
LDW R0, %DP, #0
PUSH R0
//			3.	Call sub_int()
CALL :math_sub_int
//			4.	Pop callee arguments
MAA %SP, %SP, #6	// magic number should be replaced with math_sub_int_ARGS
//			5.	Pop saved registers (none)

//	epilog
//		1.	Write return value
//			1.	DP = ret_val
LDW R0, %BP, math_sub_uint8_ARG_ret_val
MGA %DP, L, R0
LDW R0, %BP, math_sub_uint8_ARG_ret_val_hi
MGA %DP, H, R0
//			2.	*DP = ret --> *ret_val = ret
LDW R0, %BP, math_sub_uint8_LOCAL_ret
SDW R0, %DP, #0
LDW R0, %BP, math_sub_uint8_LOCAL_ret_hi
SDW R0, %DP, #1
//		2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//		3.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//		4.	Return (RTS)
RTS

// String Library (<string.h>) (string_*)

// int strcmp(const char *s1, const char *s2 [, int *ret_val])
// @brief compare two strings
// @param[in] s1: a string
// @param[in] s2: a string
// @regs (which caller-saved registers are used):
// @stack (local variables)
// ret - [bp - 2] - stores return value (before copied to caller)
// @ret 0 if s1 and s2 are equal
//      a negative value if s1 is less than s2
//      a positive value if s1 is greater than s2
// @pre The caller ensures that s1 and s2 are not NULL and are null-terminated
//      C strings.
// @c_source
// int strcmp(const char *s1, const char *s2)
// {
// 		int ret;
//		while (*s1 != '\0' && *s2 != '\0') {
//			ret = sub_uint8(*s1, *s2);
//			if (ret != 0)	goto exit;
//			s1++;
//			s2++;
//		}
//		ret = sub_uint8(*s1, *s2);
// exit:
//		return ret;
// }
.define 1 string_strcmp_ARGS			 6	// size of args "struct"
.define 1 string_strcmp_ARG_s1			 4
.define 1 string_strcmp_ARG_s1_hi		 5
.define 1 string_strcmp_ARG_s2			 6
.define 1 string_strcmp_ARG_s2_hi		 7
.define 1 string_strcmp_ARG_ret_val		 8
.define 1 string_strcmp_ARG_ret_val_hi	 9

.define 1 string_strcmp_LOCALS			-2	// size of local variables "struct"
.define 1 string_strcmp_LOCAL_ret		-2
.define 1 string_strcmp_LOCAL_ret_hi	-1
:string_strcmp
//OUT 's'
//OUT 't'
//OUT 'r'
//OUT 'i'
//OUT 'n'
//OUT 'g'
//OUT '_'
//OUT 's'
//OUT 't'
//OUT 'r'
//OUT 'c'
//OUT 'm'
//OUT 'p'
//OUT '\n'
//	prolog
//	1.	Push caller's BP to the stack
MAG R0, %BP, H
PUSH R0
MAG R0, %BP, L
PUSH R0
//	2.	BP = SP
MAA %BP, %SP, #0
//	3.	Make space for local variables
MAA %SP, %SP, string_strcmp_LOCALS

//	function body
//	R0 = *s1, R1 = *s2, R2 and R3 temp variables
//	1.	while (*s1 != '\0' && *s2 != '\0') {
:string_strcmp_loop
//		*	Evaluate loop condition
//		1.	if (*s1 == '\0') break;
//			1.	R0 = *s1.
//				1.	DP = s1
LDW R2, %BP, string_strcmp_ARG_s1
MGA %DP, L, R2
LDW R2, %BP, string_strcmp_ARG_s1_hi
MGA %DP, H, R2
//				2.	R0 = *DP
LDW R0, %DP, #0
//			2.	If R0 == '\0', goto end of loop label.
TST R0, #0
BEQ :string_strcmp_loop_end
//		2.	if (*s2 == '\0') break;
//			1.	R1 = *s2.
//				1.	DP = s2
LDW R2, %BP, string_strcmp_ARG_s2
MGA %DP, L, R2
LDW R2, %BP, string_strcmp_ARG_s2_hi
MGA %DP, H, R2
//				2.	R1 = *DP
LDW R1, %DP, #0
//			2.	If R1 == '\0', goto end of loop label.
TST R1, #0
BEQ :string_strcmp_loop_end
//	2.		ret = sub_uint8(*s1, *s2);
//		*	Use ret as return value (push &ret as ret_val arg).
//			1.	Push caller-saved registers (none - R0 and R1 are used for this
//				call only).
//			2.	Push callee arguments.
//				1.	&ret (return value)
MAA %DP, %BP, string_strcmp_LOCAL_ret
MAG R2, %DP, H
PUSH R2
MAG R2, %DP, L
PUSH R2
//				2.	*s2 (R1)
PUSH R1
//				3.	*s1 (R0)
PUSH R0
//			3.	Call math_sub_uint8()
CALL :math_sub_uint8
//			4.	Pop callee arguments
MAA %SP, %SP, math_sub_uint8_ARGS
//			5.	Pop saved registers (none)
//	3.		if (ret != 0) goto exit.
//			1.	R2 = ret[low]. If R2 is not 0, goto epilog.
LDW R2, %BP, string_strcmp_LOCAL_ret
TST R2, #0
BNE :string_strcmp_epilog
//			2.	R2 = ret[hi]. If R2 is not 0, goto epilog.
LDW R2, %BP, string_strcmp_LOCAL_ret_hi
TST R2, #0
BNE :string_strcmp_epilog
//	4.		s1++, s2++;
//			*	At this point, can overwrite R0 and R1 since their values won't
//				be used in the loop again.
//			1.	R0 = s1 low, R1 = s1 hi
LDW R0, %BP, string_strcmp_ARG_s1
LDW R1, %BP, string_strcmp_ARG_s1_hi
//			2.	Increment R0 then ADC R1 with 0 (i.e., will add carry only if
//				needed).
INC R0
ADC R1, #0
//			3.	s1 = {R1, R0}.
SDW R0, %BP, string_strcmp_ARG_s1
SDW R1, %BP, string_strcmp_ARG_s1_hi
//			4.	R0 = s2 low, R2 = s2 hi
LDW R0, %BP, string_strcmp_ARG_s2
LDW R1, %BP, string_strcmp_ARG_s2_hi
//			5.	Increment R0 then ADC R1 with 0
INC R0
ADC R1, #0
//			6.	s2 = {R1, R0}.
SDW R0, %BP, string_strcmp_ARG_s2
SDW R1, %BP, string_strcmp_ARG_s2_hi
JMP :string_strcmp_loop
:string_strcmp_loop_end
//		}
//	5.	ret = sub_uint8(*s1, *s2).
//		*	Use ret as return value (push &ret as ret_val arg).
//		1.	R0 = *s1
//			1.	DP = s1
LDW R2, %BP, string_strcmp_ARG_s1
MGA %DP, L, R2
LDW R2, %BP, string_strcmp_ARG_s1_hi
MGA %DP, H, R2
//			2.	R0 = *DP
LDW R0, %DP, #0
//		2.	R1 = *s2
//			1.	DP = s2
LDW R2, %BP, string_strcmp_ARG_s2
MGA %DP, L, R2
LDW R2, %BP, string_strcmp_ARG_s2_hi
MGA %DP, H, R2
//			2.	R1 = *DP
LDW R1, %DP, #0
//		3.	Push caller-saved registers (none).
//		4.	Push callee arguments.
//			1.	&ret (return value)
MAA %DP, %BP, string_strcmp_LOCAL_ret
MAG R2, %DP, H
PUSH R2
MAG R2, %DP, L
PUSH R2
//			2.	*s2 (R1)
PUSH R1
//			3.	*s1 (R0)
PUSH R0
//		5.	Call math_sub_uint8()
CALL :math_sub_uint8
//		6.	Pop callee arguments
MAA %SP, %SP, math_sub_uint8_ARGS
//		7.	Pop saved registers (none)

//	epilog
:string_strcmp_epilog
//	1.	Write return value
//		1.	DP = ret_val
LDW R0, %BP, string_strcmp_ARG_ret_val
MGA %DP, L, R0
LDW R0, %BP, string_strcmp_ARG_ret_val_hi
MGA %DP, H, R0
//		2.	*DP = ret --> *ret_val = ret
LDW R0, %BP, string_strcmp_LOCAL_ret
SDW R0, %DP, #0
LDW R0, %BP, string_strcmp_LOCAL_ret_hi
SDW R0, %DP, #1
//	2.	Free stack frame (SP = BP)
MAA %SP, %BP, #0
//	3.	Pop saved BP from stack
POP R0
MGA %BP, L, R0
POP R0
MGA %BP, H, R0
//	4.	Return (RTS)
RTS

//	Print command_buf
:shell_print_cmd
//	prolog - empty

//	function body
//	1.	R0 = 0; DP = &command_buf; Print "\nbuf: "
LDR R0, #0
LDA %DP, L, command_buf[0]
LDA %DP, H, command_buf[1]
OUT '\n'
OUT 'b'
OUT 'u'
OUT 'f'
OUT ':'
OUT ' '
//	2.	while (R0 < 10) {
:shell_print_cmd_loop
//		*	evaluate the condition
//			1.	If R0 - 10 >= 0, skip loop body
TST R0, #10
BPL :shell_print_cmd_loop_end
//		1.	Print *DP
LDW R1, %DP, #0
OUT R1, A
//		2.	R0++, DP++
INC R0
MAA %DP, %DP, #1
JMP :shell_print_cmd_loop
:shell_print_cmd_loop_end
//	3.	Print \n
OUT '\n'

//	epilog - empty
RTS
