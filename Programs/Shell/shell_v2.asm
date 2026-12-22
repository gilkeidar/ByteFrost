// ByteFrost Shell (Boot Sector)
// Shell needs 2 pages (512 bytes) of RAM for data

.start 0x2000

// Note on types:
// 1. All types are stored as little-endian.
// 2. char = unsigned char = uint8_t
// 3. int = int16_t 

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

// Configuration Constants
.define 2 STACK_TOP				0xEFFF

// Shell-specific Constants
.define	1 MAX_COMMAND_LEN		127
.define 1 MAX_COMMAND_NAME_LEN	5
.define 1 NUM_COMMANDS			31		// not 32 so that argc fits in same page
.define 1 PROMPT				0x5d 	// ']'
.define 1 DELIMITER_1			0x32	// ' '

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
:__start
.define 1 __start_LOCAL_ret		-2
//	1. Set up stack
//		1.	SP, BP = top of stack
LDR R0, STACK_TOP[0]
LDR R1, STACK_TOP[1]
MGA %SP, L, R0
MGA %SP, H, R1
MAA %BP, %SP, #0
//	2. int ret = main(); (no arguments)
//		1.	Allocate space for the int return type of main().
MAA %SP, %SP, #-2
//		2.	Push caller-saved registers (not needed; for demonstration)
PUSH R0
PUSH R1
PUSH R2
PUSH R3
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//		3.	Push callee arguments (needed for return value pointer)
MAA, %DP, %SP, #6
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//		4.	Call main([int *ret_val])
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
//	3. Print shell return value
//		printf("SHELL $?: %d", ret_val)
POP R0	//	R0 = ret_val low
POP R1	//	R1 = ret_val high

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

//	4. Break
BRK

:main
.define 1 main_ARG_ret_val		 4
.define 1 main_ARG_ret_val_hi	 5
.define	1 main_LOCAL			-6	// I.e., size of local variable "struct"
.define 1 main_LOCAL_ret		-2
.define 1 main_LOCAL_ret_hi		-1
.define 1 main_LOCAL_tmp1		-4
.define 1 main_LOCAL_tmp1_hi	-3
.define 1 main_LOCAL_tmp2		-6
.define 1 main_LOCAL_tmp2_hi	-5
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
MAA %SP, %SP, main_LOCAL

//	function body
//	1.	ret = sub_int(uint8_to_int('A'), uint8_to_int('B'))
//		1.	int tmp1 = uint8_to_int('A')
//			*	Don't allocate return value - use tmp1 for it (push its address
//				as ret_val arg)
//			1.	Push caller-saved registers (none needed)
//			2.	Push callee arguments
//				1.	&tmp1 (return value)
MAA %DP, %BP, main_LOCAL_tmp1
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//				2. 'A' = 65
LDR R0, #65
PUSH R0
//			3.	Call uint8_to_int()
CALL :math_uint8_to_int
//			4.	Pop callee arguments
MAA %SP, %SP, #3
//			5.	Pop saved registers (none)
//		2.	int tmp2 = uint8_to_int('B')
//			*	Same as previous - use tmp2 for return value
//			1.	Push caller-saved registers (none needed)
//			2.	Push callee arguments
//				1.	&tmp2 (return value)
MAA %DP, %BP, main_LOCAL_tmp2
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//				2.	'B' = 66
LDR R0, #65
PUSH R0
//			3.	Call uint8_to_int()
CALL :math_uint8_to_int
//			4.	Pop callee arguments
MAA %SP, %SP, #3
//			5.	Pop saved registers (none)
//		3.	ret = sub_int(tmp1, tmp2)
//			*	Don't allocate return value - use ret for it
//			1.	Push caller-saved registers (none needed)
//			2.	Push callee arguments
//				1.	&ret (return value)
MAA %DP, %BP, main_ARG_ret_val
MAG R0, %DP, H
PUSH R0
MAG R0, %DP, L
PUSH R0
//				2.	tmp2
MAA %DP, %BP, main_LOCAL_tmp2
LDW R0, %DP, #1
PUSH R0
LDW R0, %DP, #0
PUSH R0
//				3.	tmp1
MAA %DP, %BP, main_LOCAL_tmp1
LDW R0, %DP, #1
PUSH R0
LDW R0, %DP, #0
PUSH R0
//			3.	Call sub_int()
CALL :math_sub_int
//			4.	Pop callee arguments
MAA %SP, %SP, #6
//			5.	Pop saved registers (none)
//	epilog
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
// 		return x;
// }
.define 1 math_uint8_to_int_ARG_x			4
.define	1 math_uint8_to_int_ARG_ret_val		5
.define	1 math_uint8_to_int_ARG_ret_val_hi	6
:math_uint8_to_int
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

// String Library (<string.h>) (string_*)

