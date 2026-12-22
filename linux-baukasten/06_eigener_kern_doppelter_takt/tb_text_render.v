`timescale 1ns/1ps
`default_nettype none
module tb_text_render;
  reg pclk=0; always #5 pclk=~pclk;
  localparam HA=640,HFP=16,HSW=96,HTOT=800;
  localparam VA=480,VFP=10,VSW=2,VTOT=525;
  reg [9:0] hc=0, vc=0;
  always @(posedge pclk) begin
    if(hc==HTOT-1) begin hc<=0; vc<=(vc==VTOT-1)?10'd0:vc+10'd1; end
    else hc<=hc+10'd1;
  end
  wire de = (hc<HA)&&(vc<VA);
  wire hs = ~((hc>=HA+HFP)&&(hc<HA+HFP+HSW));
  wire vs = ~((vc>=VA+VFP)&&(vc<VA+VFP+VSW));
  wire [7:0] red,green,blue; wire de_o,hs_o,vs_o;
  text_gen u(.pclk(pclk),.hc(hc),.vc(vc),.de(de),.hs(hs),.vs(vs),
    .wclk(1'b0),.we(1'b0),.waddr(13'd0),.wdata(8'd0),
    .cwe(1'b0),.cwaddr(13'd0),.cwdata(8'd0),
    .red(red),.green(green),.blue(blue),.de_o(de_o),.hs_o(hs_o),.vs_o(vs_o));
  reg [9:0] hc1,hc2,vc1,vc2;
  always @(posedge pclk) begin hc1<=hc;hc2<=hc1; vc1<=vc;vc2<=vc1; end
  reg [7:0] fb [0:VA*HA-1];   // nur Gruen-Kanal
  integer px,x,y,f; integer frame=0; reg capturing=0;
  integer i; initial for(i=0;i<VA*HA;i=i+1) fb[i]=8'd0;
  always @(posedge pclk) begin
    if(vc==0 && hc==0) frame<=frame+1;
    capturing <= (frame==2);
    if(capturing && de_o && hc2<HA && vc2<VA) begin px=vc2*HA+hc2; fb[px]<=green; end
  end
  always @(posedge pclk) if(frame==3 && vc==2 && hc==0) begin
    f=$fopen("render.pgm","w");
    $fwrite(f,"P2\n640 480\n255\n");
    for(y=0;y<VA;y=y+1) for(x=0;x<HA;x=x+1) $fwrite(f,"%0d\n", fb[y*HA+x]);
    $fclose(f); $display("RENDER OK -> render.pgm"); $finish;
  end
endmodule
`default_nettype wire
