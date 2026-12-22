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

// Constants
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

