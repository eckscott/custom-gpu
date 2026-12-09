/***************************************************************************************
*
* File: tx.sv
*
* Author: Ethan Scott
* Class: ECEN 520, Fall 2026
* Date: 4 September 2026
* Module: tx
*
* Description: A UART transmitter for transmitting data over a serial connection. This
* transmitter takes CLK_FREQUENCY, BAUD_RATE, and PARITY parameters. For the PARTIY
* parameter, 0=Even and 1=Odd.
*
***************************************************************************************/

module tx #(parameter CLK_FREQUENCY=100_000_000, parameter BAUD_RATE=19_200, 
            parameter PARITY=1)(
            // clock, reset, and control signal to start tx
            input logic clk, rst, send,
            // 8 data bits to send
            input logic [7:0] din,
            // Indicates transmitter is in the middle of a transmission & output signal
            output logic busy, tx_out);
   
    // The baud period (time to transmit one bit)
    localparam BAUD_PERIOD = CLK_FREQUENCY / BAUD_RATE;
    // Free running timer to count the baud period
    localparam BAUD_TIMER_WIDTH = $clog2(BAUD_PERIOD);
    // Length of bit transmit
    localparam DIN_LENGTH = 8;
    // Idle state of transmission data
    localparam IDLE_TX = 10'b11_1111_1111;
    // Length of tx data w parity
    localparam TX_DATA_LENGTH = 9;

    // State machine constants
    typedef enum logic[2:0] {IDLE, START, BITS, PAR, STOP} StateType;
    StateType ns, cs;

    // tx_out sync registers
    logic tx_out_presync;
    // Tx bit counter
    logic [3:0] tx_bit_cnt;
    // Control signals for SM
    logic clr_bit_cnt, bit_done, shift, clr_timer, timer_done;
    // Transmit bit regstier which stores all bits to be sent over the serial line
    logic [9:0] tx_data;
    // parity bit
    logic parity_bit;
    // Free running timer to count the baud period
    logic [BAUD_TIMER_WIDTH-1:0] baud_timer;

    // Baud timer counter
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            baud_timer <= 0;
        else begin
            if (clr_timer)
                baud_timer <= 0;
            else if (baud_timer == BAUD_PERIOD - 1)
                baud_timer <= 0;
            else
                baud_timer <= baud_timer + 1;
        end
    end

    // Baud timer done signal
    assign timer_done = (baud_timer == BAUD_PERIOD - 1);

    // State machine current state transition logic
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            cs <= IDLE;
        else
            cs <= ns;
    end

    // Tx bit counter
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            tx_bit_cnt <= 0;
        else begin
            if (clr_bit_cnt)
                tx_bit_cnt <= 0;
            else if (timer_done)
                tx_bit_cnt <= tx_bit_cnt + 1;
        end        
    end
    
    // Set bit_done signal if count is data length
    assign bit_done = (tx_bit_cnt >= DIN_LENGTH);

    // Assign the parity bit based on PARITY param and din
    assign parity_bit = (^din) ^ PARITY;

    // Set the transmit line according to which state of transmission we are in 
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            tx_data <= IDLE_TX;
        else begin
            if (shift && timer_done)
                tx_data <= {1'b1, tx_data[TX_DATA_LENGTH:1]};
            else if (send)
                tx_data <= {parity_bit, din, 1'b0};
        end
    end

    // Assign tx_out_presync with the LSB of tx_data
    assign tx_out_presync = tx_data[0];

    // Sync tx_out
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            tx_out <= 1'b1;
        else 
            tx_out <= tx_out_presync;
    end

    // State machien transition logic for next state
    always_comb begin
        if (rst)
            ns = IDLE;
        else
            case (cs)
                IDLE:
                    if (send)
                        ns = START;
                    else
                        ns = IDLE;
                START:
                    if (timer_done)
                        ns = BITS;
                    else
                        ns = START;
                BITS:
                    if (timer_done && bit_done)
                        ns = PAR;
                    else
                        ns = BITS;
                PAR:
                    if (timer_done)
                        ns = STOP;
                    else
                        ns = PAR;
                STOP:
                    if (timer_done)
                        ns = IDLE;
                    else
                        ns = STOP;
                default:
                    ns = IDLE;
            endcase
    end

    // SM to set the control signals for the transmitter
    always_comb begin
        busy = 1'b1;
        clr_timer = 1'b0;
        clr_bit_cnt = 1'b0;
        shift = 1'b0;
        case (cs)
            IDLE: begin
                busy = 1'b0;
                shift = 1'b0;
                clr_timer = 1'b1;
                clr_bit_cnt = 1'b1;
            end
            START: begin
                busy = 1'b1;
                shift = 1'b1;
                clr_timer = 1'b0;
                clr_bit_cnt = 1'b0;
            end
            BITS: begin
                shift = 1'b1;
            end
            PAR: begin
                shift = 1'b1;
            end
            STOP: begin

            end
            default: begin
                busy = 1'b1;
                clr_timer = 1'b0;
                clr_bit_cnt = 1'b0;
                shift = 1'b0;
            end

        endcase
    end

endmodule