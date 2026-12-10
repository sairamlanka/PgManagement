import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Put, Query } from '@nestjs/common';
import { Role } from '@prisma/client';
import { AuthUser, CurrentUser, Roles } from '../common/decorators';
import {
  AddBedDto,
  BedQueryDto,
  CreatePropertyDto,
  CreateRoomDto,
  SetUpiDto,
  UpdateBedDto,
  UpdatePropertyDto,
  UpdateRoomDto,
} from './dto/properties.dto';
import { PropertiesService } from './properties.service';

const uuid = new ParseUUIDPipe({ version: '4' });

@Roles(Role.OWNER)
@Controller('owner')
export class PropertiesController {
  constructor(private readonly svc: PropertiesService) {}

  @Get('properties')
  list(@CurrentUser() u: AuthUser) {
    return this.svc.listProperties(u.userId);
  }

  @Post('properties')
  create(@CurrentUser() u: AuthUser, @Body() dto: CreatePropertyDto) {
    return this.svc.createProperty(u.userId, dto);
  }

  @Get('properties/:id')
  get(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    return this.svc.getProperty(u.userId, id);
  }

  @Patch('properties/:id')
  update(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: UpdatePropertyDto) {
    return this.svc.updateProperty(u.userId, id, dto);
  }

  @Put('properties/:id/upi')
  setUpi(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: SetUpiDto) {
    return this.svc.setUpi(u.userId, id, dto);
  }

  @Delete('properties/:id') @HttpCode(204)
  async archive(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.svc.archiveProperty(u.userId, id);
  }

  @Post('properties/:id/rooms')
  createRoom(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: CreateRoomDto) {
    return this.svc.createRoom(u.userId, id, dto);
  }

  @Patch('rooms/:id')
  updateRoom(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: UpdateRoomDto) {
    return this.svc.updateRoom(u.userId, id, dto);
  }

  @Delete('rooms/:id') @HttpCode(204)
  async deleteRoom(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.svc.deleteRoom(u.userId, id);
  }

  @Post('rooms/:id/beds')
  addBed(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: AddBedDto) {
    return this.svc.addBed(u.userId, id, dto);
  }

  @Patch('beds/:id')
  updateBed(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string, @Body() dto: UpdateBedDto) {
    return this.svc.updateBed(u.userId, id, dto);
  }

  @Delete('beds/:id') @HttpCode(204)
  async deleteBed(@CurrentUser() u: AuthUser, @Param('id', uuid) id: string) {
    await this.svc.deleteBed(u.userId, id);
  }

  @Get('beds')
  beds(@CurrentUser() u: AuthUser, @Query() q: BedQueryDto) {
    return this.svc.bedBoard(u.userId, q);
  }
}
