import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { BedStatus, Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import { PrismaService } from '../prisma/prisma.service';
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

const notFound = () => new NotFoundException({ code: 'NOT_FOUND', message: 'Not found' });

/** A, B, ..., Z, AA, AB ... */
export function bedLabel(index: number): string {
  let n = index;
  let s = '';
  do {
    s = String.fromCharCode(65 + (n % 26)) + s;
    n = Math.floor(n / 26) - 1;
  } while (n >= 0);
  return s;
}

type BedCounts = Record<BedStatus, number> & { total: number };
function emptyCounts(): BedCounts {
  return { total: 0, AVAILABLE: 0, OCCUPIED: 0, RESERVED: 0, MAINTENANCE: 0 };
}

/**
 * Properties, rooms and beds. Every query is scoped by ownerId so one owner can never see or change
 * another owner's data; an ID belonging to someone else gets the same 404 as an ID that doesn't exist.
 */
@Injectable()
export class PropertiesService {
  constructor(private readonly prisma: PrismaService, private readonly audit: AuditService) {}

  // ---------- properties ----------

  async listProperties(ownerId: string) {
    const properties = await this.prisma.property.findMany({
      where: { ownerId, archivedAt: null },
      orderBy: { createdAt: 'asc' },
      include: { rooms: { select: { id: true, beds: { select: { status: true } } } } },
    });
    return properties.map(({ rooms, ...p }) => {
      const beds = emptyCounts();
      for (const r of rooms) for (const b of r.beds) {
        beds.total++;
        beds[b.status]++;
      }
      return { ...p, roomCount: rooms.length, beds };
    });
  }

  async createProperty(ownerId: string, dto: CreatePropertyDto) {
    const property = await this.prisma.property.create({ data: { ownerId, ...dto } });
    await this.audit.log({ actorUserId: ownerId, action: 'property.create', entityType: 'property', entityId: property.id });
    return property;
  }

  async getProperty(ownerId: string, propertyId: string) {
    const property = await this.prisma.property.findFirst({
      where: { id: propertyId, ownerId, archivedAt: null },
      include: {
        rooms: {
          orderBy: [{ floor: 'asc' }, { roomNumber: 'asc' }],
          include: { beds: { orderBy: { label: 'asc' }, include: this.bedOccupant } },
        },
      },
    });
    if (!property) throw notFound();
    return {
      ...property,
      rooms: property.rooms.map((r) => ({ ...r, beds: r.beds.map((b) => this.shapeBed(b, r.defaultRent)) })),
    };
  }

  async updateProperty(ownerId: string, propertyId: string, dto: UpdatePropertyDto) {
    await this.assertProperty(ownerId, propertyId);
    const property = await this.prisma.property.update({ where: { id: propertyId }, data: dto });
    await this.audit.log({ actorUserId: ownerId, action: 'property.update', entityType: 'property', entityId: propertyId, metadata: { fields: Object.keys(dto) } });
    return property;
  }

  async setUpi(ownerId: string, propertyId: string, dto: SetUpiDto) {
    await this.assertProperty(ownerId, propertyId);
    const property = await this.prisma.property.update({ where: { id: propertyId }, data: dto });
    await this.audit.log({ actorUserId: ownerId, action: 'property.upi_set', entityType: 'property', entityId: propertyId, metadata: { upiVpa: dto.upiVpa } });
    return property;
  }

  /** Archives a property. Refused while any tenant is still allocated to one of its beds. */
  async archiveProperty(ownerId: string, propertyId: string) {
    await this.assertProperty(ownerId, propertyId);
    const active = await this.prisma.tenancy.count({ where: { status: 'ACTIVE', bed: { room: { propertyId } } } });
    if (active > 0) throw new ConflictException({ code: 'PROPERTY_OCCUPIED', message: 'Check out all tenants before removing this property' });
    await this.prisma.property.update({ where: { id: propertyId }, data: { archivedAt: new Date() } });
    await this.audit.log({ actorUserId: ownerId, action: 'property.archive', entityType: 'property', entityId: propertyId });
  }

  // ---------- rooms ----------

  async createRoom(ownerId: string, propertyId: string, dto: CreateRoomDto) {
    await this.assertProperty(ownerId, propertyId);
    const room = await this.prisma.room.create({
      data: {
        propertyId,
        roomNumber: dto.roomNumber,
        floor: dto.floor,
        defaultRent: BigInt(dto.rentPaise),
        beds: { create: Array.from({ length: dto.bedCount }, (_, i) => ({ label: bedLabel(i) })) },
      },
      include: { beds: { orderBy: { label: 'asc' }, include: this.bedOccupant } },
    });
    await this.audit.log({ actorUserId: ownerId, action: 'room.create', entityType: 'room', entityId: room.id, metadata: { propertyId, beds: dto.bedCount } });
    return { ...room, beds: room.beds.map((b) => this.shapeBed(b, room.defaultRent)) };
  }

  async updateRoom(ownerId: string, roomId: string, dto: UpdateRoomDto) {
    await this.assertRoom(ownerId, roomId);
    const room = await this.prisma.room.update({
      where: { id: roomId },
      data: {
        roomNumber: dto.roomNumber,
        floor: dto.floor,
        defaultRent: dto.rentPaise === undefined ? undefined : BigInt(dto.rentPaise),
      },
    });
    await this.audit.log({ actorUserId: ownerId, action: 'room.update', entityType: 'room', entityId: roomId, metadata: { fields: Object.keys(dto) } });
    return room;
  }

  /** Deletes a room only if none of its beds has ever been allocated (history stays intact). */
  async deleteRoom(ownerId: string, roomId: string) {
    await this.assertRoom(ownerId, roomId);
    const used = await this.prisma.tenancy.count({ where: { bed: { roomId } } });
    if (used > 0) throw new ConflictException({ code: 'ROOM_IN_USE', message: 'This room has tenant history and cannot be deleted' });
    await this.prisma.room.delete({ where: { id: roomId } });
    await this.audit.log({ actorUserId: ownerId, action: 'room.delete', entityType: 'room', entityId: roomId });
  }

  // ---------- beds ----------

  async addBed(ownerId: string, roomId: string, dto: AddBedDto) {
    await this.assertRoom(ownerId, roomId);
    let label = dto.label;
    if (!label) {
      const existing = await this.prisma.bed.findMany({ where: { roomId }, select: { label: true } });
      const taken = new Set(existing.map((b) => b.label));
      let i = 0;
      while (taken.has(bedLabel(i))) i++;
      label = bedLabel(i);
    }
    const bed = await this.prisma.bed.create({
      data: { roomId, label, rentOverride: dto.rentOverridePaise === undefined ? undefined : BigInt(dto.rentOverridePaise) },
    });
    await this.audit.log({ actorUserId: ownerId, action: 'bed.create', entityType: 'bed', entityId: bed.id, metadata: { roomId } });
    return bed;
  }

  /**
   * Manual status changes (Available / Reserved / Maintenance). The bed row is locked so this can't race
   * with a tenant being allocated to the same bed; a bed with an active tenant can't be changed here.
   */
  async updateBed(ownerId: string, bedId: string, dto: UpdateBedDto) {
    return this.prisma.$transaction(async (tx) => {
      const bed = await this.lockOwnedBed(tx, ownerId, bedId);
      if (dto.status && dto.status !== bed.status) {
        const active = await tx.tenancy.count({ where: { bedId, status: 'ACTIVE' } });
        if (active > 0 || bed.status === BedStatus.OCCUPIED) {
          throw new ConflictException({ code: 'BED_OCCUPIED', message: 'Check the tenant out or move them before changing this bed' });
        }
      }
      const updated = await tx.bed.update({
        where: { id: bedId },
        data: {
          status: dto.status,
          label: dto.label,
          rentOverride: dto.rentOverridePaise === undefined ? undefined : dto.rentOverridePaise === null ? null : BigInt(dto.rentOverridePaise),
        },
      });
      await this.audit.log(
        { actorUserId: ownerId, action: 'bed.update', entityType: 'bed', entityId: bedId, metadata: { from: bed.status, to: updated.status } },
        tx,
      );
      return updated;
    });
  }

  async deleteBed(ownerId: string, bedId: string) {
    await this.prisma.$transaction(async (tx) => {
      await this.lockOwnedBed(tx, ownerId, bedId);
      const used = await tx.tenancy.count({ where: { bedId } });
      if (used > 0) throw new ConflictException({ code: 'BED_IN_USE', message: 'This bed has tenant history and cannot be deleted' });
      await tx.bed.delete({ where: { id: bedId } });
      await this.audit.log({ actorUserId: ownerId, action: 'bed.delete', entityType: 'bed', entityId: bedId }, tx);
    });
  }

  /** Bed availability board: every bed across the owner's properties with its status and occupant initials. */
  async bedBoard(ownerId: string, q: BedQueryDto) {
    const beds = await this.prisma.bed.findMany({
      where: {
        status: q.status,
        room: { propertyId: q.propertyId, property: { ownerId, archivedAt: null } },
      },
      include: { room: { include: { property: { select: { id: true, name: true } } } }, ...this.bedOccupant },
      orderBy: [{ room: { property: { name: 'asc' } } }, { room: { roomNumber: 'asc' } }, { label: 'asc' }],
    });
    const summary = emptyCounts();
    const rows = beds.map((b) => {
      summary.total++;
      summary[b.status]++;
      return {
        ...this.shapeBed(b, b.room.defaultRent),
        roomId: b.roomId,
        roomNumber: b.room.roomNumber,
        floor: b.room.floor,
        propertyId: b.room.property.id,
        propertyName: b.room.property.name,
      };
    });
    return { summary, beds: rows };
  }

  // ---------- helpers ----------

  private readonly bedOccupant = {
    tenancies: {
      where: { status: 'ACTIVE' as const },
      select: { id: true, tenant: { select: { id: true, user: { select: { fullName: true } } } } },
    },
  };

  private shapeBed(
    b: { id: string; label: string; status: BedStatus; rentOverride: bigint | null; tenancies?: { id: string; tenant: { id: string; user: { fullName: string } } }[] },
    roomRent: bigint,
  ) {
    const occ = b.tenancies?.[0];
    return {
      id: b.id,
      label: b.label,
      status: b.status,
      rentPaise: b.rentOverride ?? roomRent,
      rentOverridePaise: b.rentOverride,
      occupant: occ ? { tenantId: occ.tenant.id, tenancyId: occ.id, fullName: occ.tenant.user.fullName } : null,
    };
  }

  async assertProperty(ownerId: string, propertyId: string) {
    const found = await this.prisma.property.findFirst({ where: { id: propertyId, ownerId, archivedAt: null }, select: { id: true } });
    if (!found) throw notFound();
  }

  private async assertRoom(ownerId: string, roomId: string) {
    const found = await this.prisma.room.findFirst({ where: { id: roomId, property: { ownerId, archivedAt: null } }, select: { id: true } });
    if (!found) throw notFound();
  }

  /** SELECT ... FOR UPDATE on a bed the owner owns. Shared with tenant allocation. */
  async lockOwnedBed(tx: Prisma.TransactionClient, ownerId: string, bedId: string) {
    const rows = await tx.$queryRaw<{ id: string; status: BedStatus }[]>`
      SELECT b.id, b.status FROM beds b
      JOIN rooms r ON r.id = b.room_id
      JOIN properties p ON p.id = r.property_id
      WHERE b.id = ${bedId}::uuid AND p.owner_id = ${ownerId}::uuid AND p.archived_at IS NULL
      FOR UPDATE OF b`;
    if (rows.length !== 1) throw notFound();
    return rows[0];
  }
}

