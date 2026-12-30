/*
  ByteFrost Notes
1. IDE Setup
      a. Board "Arduino NANO"
      b. CPU "ATmega328p (old bootloader)"
2. To program the Arduino - the RESET control signal (black) need to be disconnected!!.
3. To enable Serial interface, the display is configured to use 4 bits.
      a. This is achieved by using the Display constuctor with only 4 data bits, and localy using the write4bits()
4. The 4 pins that were freed are used as follows
      a. Pins 0, 1, are used by the UART for remote Keyboard and Display 
      b. Pins 3, 13 deliver the keyboard input down to the bytefrost.




  ----------------------------------------------
  LiquidCrystal Library - Hello World

  Demonstrates the use a 16x2 LCD display.  The LiquidCrystal
  library works with all LCD displays that are compatible with the
  Hitachi HD44780 driver. There are many of them out there, and you
  can usually tell them by the 16-pin interface.

  This sketch prints "Hello World!" to the LCD
  and shows the time.

  The circuit:
   LCD RS pin to digital pin 12
   LCD Enable pin to digital pin 11
   LCD D4 pin to digital pin 4
   LCD D5 pin to digital pin 5
   LCD D6 pin to digital pin 6
   LCD D7 pin to digital pin 7
   LCD R/W pin to ground
   LCD VSS pin to ground
   LCD VCC pin to 5V
   10K resistor:
   ends to +5V and ground
   wiper to LCD VO pin (pin 3)

  Library originally added 18 Apr 2008
  by David A. Mellis
  library modified 5 Jul 2009
  by Limor Fried (http://www.ladyada.net)
  example added 9 Jul 2009
  by Tom Igoe
  modified 22 Nov 2010
  by Tom Igoe
  modified 7 Nov 2016
  by Arturo Guadalupi

  This example code is in the public domain.

  http://www.arduino.cc/en/Tutorial/LiquidCrystalHelloWorld

  Programmer log:
  ===============
  System wide configuration file is C:\Users\ronke\AppData\Local\Arduino15\packages\arduino\tools\avrdude\8.0.0-arduino1\etc\avrdude.conf

Using port            : COM3
Using programmer      : arduino
Setting baud rate     : 115200
AVR part              : ATmega328P
Programming modes     : SPM, ISP, HVPP, debugWIRE
Programmer type       : Arduino
Description           : Arduino bootloader using STK500 v1 protocol
HW Version            : 3
FW Version            : 4.4

AVR device initialized and ready to accept instructions
Device signature = 1E 95 0F (ATmega328P, ATA6614Q, LGT8F328P)
Reading 3696 bytes for flash from input file Display.ino.hex
in 1 section [0, 0xe6f]: 29 pages and 16 pad bytes
Writing 3696 bytes to flash
Writing | ################################################## | 100% 0.49s
3696 bytes of flash written
Avrdude done.  Thank you.

*/
#define TEST_INPUT

// include the library code:
#include <LiquidCrystal.h>
#define ROWS 4
#define COLS 20
#define PRINT_CHAR 0
#define ESCAPE_CHAR 1
#define QUEUE_SIZE 512  // Note that the Producer does not stop if the queue is full. 
                        // Once the Producer (queue_pos) passes the Consumer (queue_base), QUEUE_SIZE of text is lost.
                        // This actually gives a clean start which is better than dropping letters whenever the queue is full which results in arbitrary missing letters.

// Library functions

#define setPin(b) ((b) < 8 ? PORTD |= (1 << (b)) : PORTB |= (1 << (b - 8)))

#define clrPin(b) ((b) < 8 ? PORTD &= ~(1 << (b)) : PORTB &= ~(1 << (b - 8)))

#define tstPin(b) ((b) < 8 ? (PORTD & (1 << (b))) != 0 : (PORTB & (1 << (b - 8))) != 0)


typedef struct queue_item {
  byte input_char;  // Input character
  byte type;        // How to print ('A' or 'I')
} Character;

// initialize the library by associating any needed LCD interface pin
// with the arduino pin number it is connected to
const int rs = 12, en = 11, d0 = 1, d1 = 0, d2 = 13, d3 = 3, d4 = 4, d5 = 5, d6 = 6, d7 = 7;  // d0 and d1 are switched in the implementation
// byte display_data_out[] = {d0, d1, d2, d3, d4, d5, d6, d7};
byte display_data_out[] = { d4, d5, d6, d7 };
// LiquidCrystal lcd(rs, en, d0, d1, d2, d3, d4, d5, d6, d7);  // Initialize for 8bit
LiquidCrystal lcd(rs, en, d4, d5, d6, d7);  // Initialize for 4bit

void pulseEnable(void) {
  clrPin(en);
  delayMicroseconds(10);
  setPin(en);
  delayMicroseconds(15);
  clrPin(en);
  delayMicroseconds(12);
}

void write4bits(uint8_t value) {
  PORTD = ((value & 0x0f) << 4) | (PORTD & 0x0f);  // PD4, PD5, PD6, PD7  <- value  | dont change D3:D0
  pulseEnable();
}
#if 0
void write8bits(uint8_t value) {
  //PORTD = value;

  //Serial.print("Printing ");
  //Serial.println((char) value);

  int i;
  for (i = 0; i < 8; i++)
  {
    digitalWrite(display_data_out[i], (value >> i) & 0x01);
  }

  pulseEnable();
}
#endif

// write either command or data, with automatic 4/8-bit selection
void send(uint8_t value, uint8_t mode) {
  digitalWrite(rs, mode);

  // write8bits(value);

  write4bits(value >> 4);
  write4bits(value);
}

inline size_t write(uint8_t value) {
  send(value, HIGH);
  return 1;  // assume sucess
}

// Library functions

void scroll_up();
void new_line();
int convert_input(byte* input);
void disp_write(char input);



byte input_char;                // Input from data_bus_in
bool valid_input;               // Whether or not reading value from data_bus_in
int cur_row;                    // Current row
int cur_col;                    // Current column
byte shadow[ROWS][COLS];        // Shadow of display
byte disp_buffer[ROWS * COLS];  //  Display buffer
int buffer_index;               //  Buffer index

// Buffer (queue)
Character queue[QUEUE_SIZE];  // Input queue
uint16_t queue_base = 0;          // Base index of queue
uint16_t queue_pos = 0;           // Position in queue

// Computer Bus vars
byte disp_en = 2;
byte disp_en_val;
byte ascii_or_int = 10;                                 // D10 If 0: Print as ASCII; if 1: Print as integer (hex)
byte data_bus_in[] = { 14, 15, 16, 17, 18, 19, 8, 9 };  // A0, A1, A2, A3, A4, A5, D8, D9
byte kbd_data = d2;                                     // d2 = 13
byte kbd_clk = d3;                                      // d3 = 3

// Edge detector vars
bool was_low = true;   // For positive edge
bool was_high = true;  // For negative edge

void scroll_up() {
  // Scroll upwards
  int i, j;
  for (i = 1; i < ROWS; i++) {
    lcd.setCursor(0, i - 1);
    for (j = 0; j < COLS; j++) {
      /*if(shadow[i - 1][j] != shadow[i][j])
      {
        write(shadow[i][j]);
      }*/
      shadow[i - 1][j] = shadow[i][j];
      //lcd.setCursor(j, i - 1);
      //lcd.write(shadow[i-1][j]);
      write(shadow[i - 1][j]);
    }
  }

  lcd.setCursor(0, ROWS - 1);
  for (j = 0; j < COLS; j++) {
    shadow[ROWS - 1][j] = ' ';
    write(' ');
  }
}

void new_line() {
  // Set cursor to new_line
  cur_row++;
  cur_col = 0;
  if (cur_row >= ROWS) {
    cur_row = ROWS - 1;
    scroll_up();
  }

  lcd.setCursor(cur_col, cur_row);
  Serial.println();
}

int convert_input(byte* input) {
  if (*input < 10) {
    *input = *input + 48;
    return PRINT_CHAR;
  }
  if (*input < 16) {
    *input = *input - 10 + 'A';
    return PRINT_CHAR;
  }

  // // ESCAPE SEQUENCES
  // if (*input == 0x10)
  // {
  //   // NEWLINE
  //   new_line();
  //   return ESCAPE_CHAR;
  // }

  // return PRINT_CHAR;
}

void disp_write(unsigned char input) {
  if (cur_col >= COLS) {
    // Overflowed cols, change cursor position to first line on next row
    cur_col = 0;
    cur_row++;

    if (cur_row >= ROWS)  // Overflowed, go back to first position
    {
      //cur_row = cur_col = 0;
      scroll_up();
      cur_row = ROWS - 1;
      cur_col = 0;
    }

    lcd.setCursor(cur_col, cur_row);
  }
  //lcd.setCursor(cur_col, cur_row);
  //lcd.write(input);

  write(input);
  Serial.write(input);
  // Write character to shadow
  shadow[cur_row][cur_col] = input;
  cur_col++;
}


byte input_type;
Character curr_char;
int num_interrupts = 0;

void send_char_to_ByteFrost(byte inputChar) {
  /*
  * The format is similar to the original UART with a leading 'Start' bit that is used by the HW
  * to indicate the charecter is ready. 
  * The main difference from directly connecting to the ByteFrost HW is that it avoids the need to have a local clock at 57,600 Hz.
  * 
  * In PCB the order of the bits is revesed! 
  * In Breadboard the first bit sent is lsb and the last is msb
  * In the PCB the first bit sent is msb and last is lsb
  */
  int i;
  /*
  * Clock line should always be 0
  */
  digitalWrite(kbd_clk, 0);

  // Leading 1 Start bit indicating "Ready" when it reaches the 9th position

  digitalWrite(kbd_data, 1);
  delayMicroseconds(1);
  digitalWrite(kbd_clk, 1);  // Load data
  delayMicroseconds(1);
  digitalWrite(kbd_clk, 0);  // Finish at zero

  // Breadboard order: for (i = 0; i < 8; i++)
  // PCB Order:        for (i = 7; i >= 0 ; i--)
  for (i = 7; i >= 0; i--) {
    digitalWrite(kbd_data, (inputChar >> i) & 0x01);
    delayMicroseconds(1);
    digitalWrite(kbd_clk, 1);
    delayMicroseconds(1);
    digitalWrite(kbd_clk, 0);  // Finish at zero
  }
}
void disp_en_handler() {
  // Read input and add to queue
  input_type = (PINB & 0x04) >> 2;                    // PB2
                                                      // input_type = (analogRead(A6) > 100); RK: This test failed as analog read takes 100uS, so it work nice while clock is slow but cannot fit ByteFrost at 400KHz!
  input_char = (PINC & 0x3f) | ((PINB & 0x03) << 6);  // PB1, PB0, PC5..PC0

  queue[queue_pos++] = { input_char, input_type };
  if (queue_pos >= QUEUE_SIZE)
    queue_pos = 0;
}

void setup() {
  // set up the LCD's number of columns and rows:
  lcd.begin(COLS, ROWS);
  lcd.cursor();
  lcd.blink();

  // Set data_bus_in pins
  pinMode(disp_en, INPUT);       //  Set D13 as "display_enable" input
  pinMode(ascii_or_int, INPUT);  //  Set D8 as "ascii or integer" input
  pinMode(kbd_data, OUTPUT);
  pinMode(kbd_clk, OUTPUT);

  int i;
  for (i = 0; i < sizeof(data_bus_in); i++) {
    pinMode(data_bus_in[i], INPUT);
  }

  for (i = 0; i < sizeof(display_data_out); i++)
    pinMode(display_data_out[i], OUTPUT);

  valid_input = false;
  cur_row = 0;
  cur_col = 0;

  // Initialize display shadow to store all spaces (32)
  memset(shadow, 32, sizeof(shadow));

  buffer_index = 0;

  // Setup interrupt handling
  attachInterrupt(digitalPinToInterrupt(disp_en), disp_en_handler, RISING);  // inverted source signal so both display and the display register should react to rising edge of disp_en signal

  // Serial.begin(57600); // open the serial port at 57600 bps:
  Serial.begin(115200);
}
byte inputChar;
void loop() {
  if (Serial.available() > 0) {
    inputChar = Serial.read();
    send_char_to_ByteFrost(inputChar);
#if 0
      // Debug - echo the charecter on the display
      // Read input and add to queue
      input_type = 0; // ASCII     
      input_char = inputChar;
      queue[queue_pos++] = {input_char, input_type};
      if(queue_pos >= QUEUE_SIZE)
          queue_pos = 0;
#endif
  }

  if (queue_pos != queue_base) {

    // Queue not empty - print first character
    curr_char = queue[queue_base];
    if (!curr_char.type)  // Interpret value as ASCII. Control charecters must be sent as ASCII, not as Integer.
    {
      //Serial.println("Printing ascii");
      if (curr_char.input_char == 0x10)  // New line
      {
        new_line();
      } else {
        //Serial.print("curr_char.input_char: ");
        //Serial.println(curr_char.input_char);
        disp_write(curr_char.input_char);
      }
    } else  // Interpret value as Hex Integer
    {
      // Print as two 4-byte characters (print in hex)
      byte high_digit = curr_char.input_char >> 4;
      byte low_digit = curr_char.input_char & 0x0f;
     
      convert_input(&high_digit);
      disp_write(high_digit);
     
      convert_input(&low_digit);
      disp_write(low_digit);
    }
    queue_base++;
    if (queue_base >= QUEUE_SIZE)
      queue_base = 0;
  }
}
