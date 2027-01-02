`timescale 1ns/1ps
module z80_dma_readback_tb;
    reg clk = 0, rst_n = 0, wr = 0, rd = 0;
    reg [7:0] data;
    wire [7:0] result;
    wire busy;
    always #5 clk = !clk;

    z80_dma dut (
        .clk_sys(clk), .rst_n(rst_n), .run(1'b1),
        .port_we(wr), .port_re(rd), .port_wdata(data), .port_rdata(result),
        .dma_active(busy), .dma_bus_grant(1'b1),
        .dma_mem_req(), .dma_mem_addr(), .dma_mem_we(), .dma_mem_wdata(),
        .dma_mem_accept(1'b1), .dma_mem_rvalid(1'b1), .dma_mem_rdata(8'h55),
        .dma_io_we(), .dma_io_re(), .dma_io_addr(), .dma_io_wdata(), .dma_io_rdata(8'haa)
    );

    task write_byte(input [7:0] value);
        begin
            wr = 1; data = value; @(negedge clk); wr = 0;
        end
    endtask

    // Advance cyclically past the current field. The baseline falls back
    // to the status slot if none of the other six fields is selected.
    function integer advance(input integer pos, input [6:0] mask);
        integer i;
        begin
            advance = 0;
            for (i=6; i>0; i=i-1)
                if (mask[(pos+i)%7]) advance = (pos+i)%7;
        end
    endfunction

    task check_cursor(input integer expected);
        begin
            if (dut.read_ptr !== expected[2:0])
                $fatal(1,"mask %h expected slot %d got %d",dut.read_mask,expected,dut.read_ptr);
        end
    endtask

    task check_byte(input [7:0] expected);
        begin
            if (result !== expected)
                $fatal(1,"slot %d expected %h got %h",dut.read_ptr,expected,result);
            rd=1; @(negedge clk); rd=0;
        end
    endtask

    integer mask, pos, i, a, b;
    reg [15:0] expected_a, expected_b;
    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        for (mask=0; mask<128; mask=mask+1) begin
            write_byte(8'hbb); write_byte(mask[7:0]);
            pos = advance(6,mask[6:0]);
            check_cursor(pos);
            for (i=0; i<14; i=i+1) begin
                rd=1; @(negedge clk); rd=0;
                pos=advance(pos,mask[6:0]);
                check_cursor(pos);
            end
            write_byte(8'ha7);
            check_cursor(advance(6,mask[6:0]));
        end
        for (a=0; a<4; a=a+1)
            for (b=0; b<4; b=b+1) begin
                write_byte(8'hc3);
                write_byte(8'h7d); // A -> B, one byte, 0000 -> FFFF
                write_byte(0); write_byte(0); write_byte(1); write_byte(0);
                write_byte({2'b00,a[1:0],4'h4});
                write_byte({2'b00,b[1:0],4'h0});
                write_byte(8'had); write_byte(8'hff); write_byte(8'hff);
                write_byte(8'hcf); write_byte(8'h87);
                repeat(20) @(negedge clk);
                if (busy !== 0) $fatal(1,"DMA did not complete");
                expected_a = a==0 ? 16'hffff : a==1 ? 16'h0001 : 16'h0000;
                expected_b = b==0 ? 16'hfffe : b==1 ? 16'h0000 : 16'hffff;
                write_byte(8'ha7);
                check_byte(8'h1f); check_byte(1); check_byte(0);
                check_byte(expected_a[7:0]); check_byte(expected_a[15:8]);
                check_byte(expected_b[7:0]); check_byte(expected_b[15:8]);
            end
        $display("PASS DMA readback: 128 masks, restart, 16 port step combinations and 16-bit wrap");
        $finish;
    end
endmodule
