`timescale 1ns/1ps
module next_sprites_tb;
    reg clk=0, run=0, we=0, nr=0, start=0, pic=1;
    reg [15:0] port_addr;
    reg [7:0] data, regno, row, x;
    wire opaque;
    wire [7:0] rgb, control, transparent;
    always #5 clk = ~clk;
    next_sprites dut(clk,run,we,port_addr,data,nr,regno,data,start,pic,row,x,1'b1,
                     opaque,rgb,control,transparent);
    task put;
        input [15:0] a;
        input [7:0] d;
        begin
            port_addr=a; data=d; we=1;
            @(negedge clk); we=0;
        end
    endtask
    task write_nr;
        input [7:0] a,d;
        begin
            regno=a; data=d; nr=1;
            @(negedge clk); nr=0;
        end
    endtask
    task line;
        input [7:0] y;
        begin
            row=y; start=1; @(negedge clk); start=0;
            repeat(2600) @(negedge clk);
            if (dut.state !== 0 || dut.valid !== 0) $fatal(1,"missed row deadline");
        end
    endtask
    task check;
        input [7:0] col;
        input [8:0] expected;
        begin
            x=col; @(negedge clk);
            if (opaque !== expected[8] || (opaque && rgb !== expected[7:0]))
                $fatal(1,"x=%d expected %h got %b %h",x,expected,opaque,rgb);
        end
    endtask
    integer i;
    initial begin
        repeat(3) @(negedge clk);
        run=1;
        repeat(130) @(negedge clk);
        if (control !== 0 || transparent !== 8'he3) $fatal(1,"reset");
        write_nr('h15,1);
        put('h303b,0);
        for (i=0;i<256;i=i+1) put('h015b,i);
        put('h303b,'hbf);
        for (i=0;i<128;i=i+1) put('h5b,'h35);
        if (dut.upload !== 0) $fatal(1,"pattern wrap");
        put('h303b,0);
        for (i=0;i<127;i=i+1) begin
            put('h57,32); put('h57,32); put('h57,0); put('h57,'h80);
        end
        put('h57,32); put('h57,32); put('h57,'ha0); put('h57,'hff); put('h57,'hc0);
        if (dut.slot !== 0) $fatal(1,"slot wrap");
        line(0); check(0,0);
        line(1); check(0,'h100); check(1,'h1a5); check(16,0);
        write_nr('h15,'h41);
        line(2); check(0,'h110);
        line(3); check(0,'h120); check(15,'h12f);
        // Last slot now wins. X=-2, Y=-1 and clockwise rotation with both mirrors.
        write_nr('h15,1);
        put('h303b,127);
        put('h57,30); put('h57,31); put('h57,'h0e); put('h57,'h80);
        line(0); line(1); check(0,'h12e); check(14,'h10e);
        line(2); check(0,'h12d); check(1,'h13d);
        write_nr('h4b,'h3b);
        line(3); check(1,'h13c); line(22); check(1,'h131);
        line(23); check(0,0);
        run=0; @(negedge clk); run=1;
        repeat(130) @(negedge clk);
        write_nr('h15,1);
        line(0); line(1); check(0,0);
        $display("PASS next_sprites_tb: 128 overlapping slots, both formats, wrap, priority, transforms and reset");
        $finish;
    end
endmodule
