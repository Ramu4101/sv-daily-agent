// APB4-style slave register bank: pstrb, wait state, W1C, and pslverr
module apb_slave_regs (
    input  logic        pclk,
    input  logic        presetn,
    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [7:0]  paddr,
    input  logic [31:0] pwdata,
    input  logic [3:0]  pstrb,
    output logic [31:0] prdata,
    output logic        pready,
    output logic        pslverr,
    input  logic        hw_busy,
    input  logic        hw_ovf_pulse,
    output logic [7:0]  cfg_ctrl
);
    // Word-aligned register map
    localparam logic [7:0]  ADDR_CTRL   = 8'h00; // RW: [7:4] thresh, [1:0] mode/en
    localparam logic [7:0]  ADDR_STATUS = 8'h04; // [1] W1C ovf, [0] RO busy
    localparam logic [7:0]  ADDR_DATA   = 8'h08; // RW: 32b data (1 wait state)
    localparam logic [7:0]  ADDR_ID     = 8'h0C; // RO: fixed device ID
    localparam logic [31:0] SLAVE_ID    = 32'hA5B4_0027;

    logic [7:0]  reg_ctrl;
    logic        reg_ovf, wait_done;
    logic [31:0] reg_data, strb_mask;
    logic        apb_access, need_wait, apb_fire, wr_fire, rd_fire;
    logic        addr_invalid, ro_write_err, sw_w1c_ovf;

    // Handshake, wait-state stall (DATA only), and error decode
    assign apb_access   = psel && penable;
    assign need_wait    = apb_access && (paddr == ADDR_DATA) && !wait_done;
    assign pready       = !need_wait;
    assign apb_fire     = apb_access && pready;
    assign wr_fire      = apb_fire && pwrite;
    assign rd_fire      = apb_fire && !pwrite;
    assign addr_invalid = (paddr[1:0] != 2'b00) || (paddr > ADDR_ID);
    assign ro_write_err = pwrite && (paddr == ADDR_ID);
    assign pslverr      = apb_fire && (addr_invalid || ro_write_err);
    assign sw_w1c_ovf   = wr_fire && (paddr == ADDR_STATUS) && pstrb[0] && pwdata[1];
    assign strb_mask    = {{8{pstrb[3]}}, {8{pstrb[2]}}, {8{pstrb[1]}}, {8{pstrb[0]}}};
    assign cfg_ctrl     = reg_ctrl;

    always_ff @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            reg_ctrl  <= 8'h00;
            reg_ovf   <= 1'b0;
            reg_data  <= 32'h0;
            wait_done <= 1'b0;
        end else begin
            // Insert 1 wait state on ADDR_DATA; recover cleanly if psel drops
            if (need_wait)               wait_done <= 1'b1;
            else if (apb_fire || !psel)  wait_done <= 1'b0;

            // CTRL: ignore writes to reserved bits [3:2]
            if (wr_fire && (paddr == ADDR_CTRL) && pstrb[0]) begin
                reg_ctrl[1:0] <= pwdata[1:0];
                reg_ctrl[7:4] <= pwdata[7:4];
            end
            // DATA: byte-masked write using APB4 pstrb
            if (wr_fire && (paddr == ADDR_DATA))
                reg_data <= (reg_data & ~strb_mask) | (pwdata & strb_mask);
            // STATUS.ovf: HW set wins over simultaneous SW W1C
            if (hw_ovf_pulse)      reg_ovf <= 1'b1;
            else if (sw_w1c_ovf)   reg_ovf <= 1'b0;
        end
    end

    // Read mux: drive 0 outside valid completing reads
    always_comb begin
        prdata = 32'h0;
        if (rd_fire && !addr_invalid) begin
            case (paddr)
                ADDR_CTRL:   prdata = {24'h0, reg_ctrl};
                ADDR_STATUS: prdata = {30'h0, reg_ovf, hw_busy};
                ADDR_DATA:   prdata = reg_data;
                ADDR_ID:     prdata = SLAVE_ID;
                default:     prdata = 32'h0;
            endcase
        end
    end
endmodule
